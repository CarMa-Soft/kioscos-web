// Factura electrónica: el comprobante impreso (58 o 76 mm, como el ticket) con su CAE y el QR de ARCA.
// Los datos salen de la factura guardada (los del negocio, como estaban al emitirla), no de Ajustes.
import { esc, plata, cant } from './ui.js';
import { imprimir } from './impresion.js';

const CONDICION_EMISOR = { monotributo: 'Responsable Monotributo', exento: 'IVA Sujeto Exento', responsable_inscripto: 'IVA Responsable Inscripto' };
export const CONDICION_RECEPTOR = { 1: 'IVA Responsable Inscripto', 4: 'IVA Sujeto Exento', 5: 'Consumidor Final', 6: 'Responsable Monotributo',
  13: 'Monotributista Social', 15: 'IVA No Alcanzado', 16: 'Monotributo Trabajador Independiente Promovido' };
const DOC = { 80: 'CUIT', 96: 'DNI' };
const dia = f => f ? f.split('-').reverse().join('/') : '';
const cuitConGuiones = c => `${c.slice(0, 2)}-${c.slice(2, 10)}-${c.slice(10)}`;
export const esNota = c => [3, 8, 13].includes(+c.tipo);
export const numeroFactura = c => `${String(c.punto_venta).padStart(5, '0')}-${String(c.numero).padStart(8, '0')}`;

// Especificación del QR de ARCA, versión 1. El documento del receptor va solo si está identificado.
export function textoQr(c) {
  const d = { ver: 1, fecha: c.fecha, cuit: +c.emisor.cuit, ptoVta: +c.punto_venta, tipoCmp: +c.tipo, nroCmp: +c.numero, importe: +c.importe, moneda: 'PES', ctz: 1,
    ...(+c.doc_tipo !== 99 ? { tipoDocRec: +c.doc_tipo, nroDocRec: +c.doc_nro } : {}), tipoCodAut: 'E', codAut: +c.cae };
  return 'https://www.arca.gob.ar/fe/qr/?p=' + btoa(JSON.stringify(d));
}
async function imagenQr(texto) {
  const { default: qrcode } = await import('https://cdn.jsdelivr.net/npm/qrcode-generator@2.0.4/+esm');
  const q = qrcode(0, 'L'); q.addData(texto); q.make();
  const n = q.getModuleCount(), borde = 4, celda = 6, canvas = document.createElement('canvas');
  canvas.width = canvas.height = celda * (n + borde * 2);
  const g = canvas.getContext('2d');
  g.fillStyle = '#fff'; g.fillRect(0, 0, canvas.width, canvas.height); g.fillStyle = '#000';
  for (let y = 0; y < n; y++) for (let x = 0; x < n; x++) if (q.isDark(y, x)) g.fillRect((x + borde) * celda, (y + borde) * celda, celda, celda);
  return canvas.toDataURL('image/png');
}

const pct = n => String(+n).replace('.', ',') + '%';
const renglon = (t, v) => `<tr><td>${t}</td><td class="n">${plata(v)}</td></tr>`;
// Factura de varios tickets: lo que tiene igual nombre, precio e IVA va en un solo renglón
export function juntar(items) {
  const r = new Map(), centavos = n => Math.round(+n * 100);
  for (const i of items) {
    const k = [i.nombre, i.por_peso, centavos(i.importe / i.cantidad), i.iva ?? '', i.iva_tipo ?? ''].join('|'), x = r.get(k);
    if (!x) r.set(k, { ...i, cantidad: +i.cantidad, importe: +i.importe, ...(i.neto != null ? { neto: +i.neto } : {}) });
    else { x.cantidad = Math.round((x.cantidad + +i.cantidad) * 1000) / 1000; x.importe = (centavos(x.importe) + centavos(i.importe)) / 100; if (i.neto != null) x.neto = (centavos(x.neto) + centavos(i.neto)) / 100; }
  }
  return [...r.values()];
}
// Los renglones y el total. En A van netos, con el neto (si hay más de una) y el IVA de cada alícuota; en B y C, precios finales.
function cuerpo(c) {
  const d = c.armada ? { ...c.detalle, items: juntar(c.detalle.items) } : c.detalle, ajuste = +d.ajuste, ren = (i, v) => `<tr><td>${cant(i.cantidad)}${i.por_peso ? ' kg' : ''} x ${esc(i.nombre)}${c.letra === 'A' && i.iva_tipo ? ` <span class="chico">(${i.iva_tipo === 'gravado' ? pct(i.pct) : i.iva_tipo === 'exento' ? 'exento' : 'no grav.'})</span>` : ''}</td><td class="n">${plata(v)}</td></tr>`;
  const total = `<tr class="grande"><td>TOTAL</td><td class="n">${plata(c.importe)}</td></tr>`;
  if (c.letra === 'A') {
    return `<table>${d.items.map(i => ren(i, i.neto ?? i.importe)).join('')}</table><hr>
    <table>${d.iva.length > 1 ? d.iva.map(x => renglon(`Neto gravado ${pct(x.pct)}`, x.base)).join('') : +d.neto ? renglon('Neto gravado', d.neto) : ''}${+d.no_gravado ? renglon('No gravado', d.no_gravado) : ''}${+d.exento ? renglon('Exento', d.exento) : ''}
      ${d.iva.map(x => renglon(`IVA ${pct(x.pct)}`, x.importe)).join('')}${+d.tributos ? renglon('Impuestos internos', d.tributos) : ''}${total}</table>
    ${[6, 13, 16].includes(+c.condicion_iva) ? '<div class="chico">El crédito fiscal discriminado en el presente comprobante solo podrá ser computado a efectos del Procedimiento permanente de transición al Régimen General.</div>' : ''}`;
  }
  return `<table>${d.items.map(i => ren(i, i.importe)).join('')}</table><hr>
    <table>${Math.abs(ajuste) > 0.004 ? `<tr><td>${ajuste < 0 ? 'Descuentos' : 'Recargos'}${esNota(c) ? ' de la venta' : ''}</td><td class="n">${ajuste < 0 ? '-' : '+'}${plata(Math.abs(ajuste))}</td></tr>` : ''}${total}</table>
    ${c.letra === 'B' ? `<hr><div class="chico">Régimen de Transparencia Fiscal al Consumidor (Ley 27.743)</div><table>${renglon('IVA Contenido', d.iva_total)}${renglon('Otros Impuestos Nacionales Indirectos', d.internos || 0)}</table>` : ''}`;
}

export function htmlFactura(c, cfg, qr) {
  const e = c.emisor, identificado = +c.doc_tipo !== 99;
  return `<div class="ticket${String(cfg.papel) === '76' ? ' p76' : ''}">
    ${c.entorno === 'homologacion' ? '<div class="c grande">PRUEBA - SIN VALOR FISCAL</div><hr>' : ''}
    <div class="c grande">${esc(e.razon_social)}</div>
    ${cfg.negocio?.nombre && cfg.negocio.nombre !== e.razon_social ? `<div class="c">${esc(cfg.negocio.nombre)}</div>` : ''}
    <div class="c">${esc(e.domicilio)}</div><div class="c">CUIT ${esc(cuitConGuiones(e.cuit))}</div>
    <div class="c">${esc(CONDICION_EMISOR[e.condicion_iva] || '')}</div>
    ${e.iibb ? `<div class="c">Ingresos brutos: ${esc(e.iibb)}</div>` : ''}
    <div class="c">Inicio de actividades: ${dia(e.inicio_actividades)}</div><hr>
    <div class="c grande">${esNota(c) ? 'NOTA DE CRÉDITO' : 'FACTURA'} ${esc(c.letra)}</div><div class="c">Cód. ${String(c.tipo).padStart(3, '0')}</div>
    <div class="c">N° ${numeroFactura(c)}</div><div class="c">Fecha: ${dia(c.fecha)}</div>
    ${esNota(c) && c.asociado ? `<div class="c">Factura asociada: ${esc(c.letra)} ${numeroFactura(c.asociado)} del ${dia(c.asociado.fecha)}</div>` : ''}<hr>
    ${identificado ? `${c.receptor ? `<div>${esc(c.receptor)}</div>` : ''}<div>${DOC[c.doc_tipo] || 'Doc.'} ${esc(+c.doc_tipo === 80 ? cuitConGuiones(c.doc_nro) : c.doc_nro)}</div>
      ${c.domicilio ? `<div>${esc(c.domicilio)}</div>` : ''}` : ''}
    <div>${+c.condicion_iva === 5 ? 'A CONSUMIDOR FINAL' : esc(CONDICION_RECEPTOR[c.condicion_iva] || '')}</div><hr>
    ${cuerpo(c)}<hr>
    <div class="c">CAE ${esc(c.cae)}</div><div class="c">Vencimiento del CAE: ${dia(c.cae_vence)}</div>
    <div class="c"><img src="${qr}" width="150" height="150" alt="QR de ARCA"></div>
    <div class="c chico">${c.armada ? `Tickets ${c.tickets.map(t => `#${t.numero}`).join(', ')}` : `Ticket #${c.venta_numero}`}</div></div>`;
}

export async function imprimirFactura(c, cfg) {
  const qr = await imagenQr(textoQr(c));
  const img = new Image(); img.src = qr;
  await img.decode().catch(() => {});      // que la imagen esté lista antes de imprimir
  imprimir(htmlFactura(c, cfg, qr));
}
