// Elegir un período (chips Hoy, 7 días, Este mes… y "Elegir fechas" con desde y hasta). Lo usan la ficha de stock y los
// movimientos de la cuenta del cliente y del proveedor. El estado es un objeto { tipo, desde, hasta } de cada pantalla:
// así cada una recuerda el suyo al pasar de un producto, cliente o proveedor a otro.
import { $, $$, aviso, esc, plata, fechaAnio } from './ui.js';

const dia = d => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
const sumar = (d, n) => { const x = new Date(d); x.setDate(x.getDate() + n); return x; };
const RANGOS = {
  hoy: ['Hoy', () => { const h = new Date(); return [h, h]; }],
  semana: ['7 días', () => [sumar(new Date(), -6), new Date()]],
  mes: ['Este mes', () => { const h = new Date(); return [new Date(h.getFullYear(), h.getMonth(), 1), h]; }],
  mes_pasado: ['Mes pasado', () => { const h = new Date(); return [new Date(h.getFullYear(), h.getMonth() - 1, 1), new Date(h.getFullYear(), h.getMonth(), 0)]; }],
  noventa: ['90 días', () => [sumar(new Date(), -89), new Date()]],
  anio: ['Este año', () => { const h = new Date(); return [new Date(h.getFullYear(), 0, 1), h]; }],
  todo: ['Todo', () => [null, null]],
  otro: ['Elegir fechas', null],
};

// Pone desde y hasta (AAAA-MM-DD; '' en "Todo") según el tipo elegido.
export function fijar(estado) {
  if (estado.tipo === 'otro') return estado;
  const [a, b] = RANGOS[estado.tipo][1]();
  estado.desde = a ? dia(a) : ''; estado.hasta = b ? dia(b) : '';
  return estado;
}

// ¿La fecha (timestamp o AAAA-MM-DD) cae en el período? Se compara el día de la hora local.
export function enPeriodo(fecha, estado) {
  if (!estado.desde && !estado.hasta) return true;
  const d = String(fecha).length === 10 ? String(fecha) : dia(new Date(fecha));
  return (!estado.desde || d >= estado.desde) && (!estado.hasta || d <= estado.hasta);
}

// Los chips y, con "Elegir fechas", los dos campos. sinTodo: sin el chip "Todo" (la ficha de stock).
export function htmlPeriodo(estado, { sinTodo = false } = {}) {
  return `<div class="chips" data-periodo>${Object.entries(RANGOS).filter(([k]) => !(sinTodo && k === 'todo'))
      .map(([k, [n]]) => `<button type="button" class="chip ${estado.tipo === k ? 'elegido' : ''}" data-r="${k}">${n}</button>`).join('')}</div>
    ${estado.tipo === 'otro' ? `<div class="fila r-fechas"><label>Desde <input class="input" type="date" data-desde value="${estado.desde}"></label>
      <label>Hasta <input class="input" type="date" data-hasta value="${estado.hasta}"></label></div>` : ''}`;
}

// Los clics de lo que armó htmlPeriodo dentro de raiz; alCambiar se llama con el período ya fijado.
export function activarPeriodo(raiz, estado, alCambiar) {
  $$('[data-periodo] [data-r]', raiz).forEach(b => b.onclick = () => { estado.tipo = b.dataset.r; fijar(estado); alCambiar(); });
  const tilde = $('[data-detalle]', raiz);
  if (tilde) tilde.onchange = () => { estado.detalle = tilde.checked; };
  const desde = $('[data-desde]', raiz), hasta = $('[data-hasta]', raiz);
  if (!desde) return;
  const cambiar = () => {
    const d = desde.value, h = hasta.value;
    if (!d || !h) return;
    if (h < d) return aviso('"Hasta" tiene que ser igual o posterior a "Desde"');
    estado.desde = d; estado.hasta = h; alCambiar();
  };
  desde.onchange = cambiar; hasta.onchange = cambiar;
}

// Movimientos de una cuenta (cliente o proveedor), del más nuevo al más viejo, cada uno con su `saldo` después (calculado con
// todos). Arma el título con los chips del período y la tabla: Fecha, Concepto, lo que suma, lo que resta, Saldo y una columna
// extra opcional. Abajo, el saldo anterior al período y los totales. Después hay que llamar a activarPeriodo en la caja.
// Con pdf, al lado de los chips van la tilde "Con el detalle de cada compra" (estado.detalle) y el botón 📄 PDF (data-pdf).
// o: { titulo (html), suma, resta (títulos), concepto(x), extra(x)?, clase(x)?, vacio, pdf? }
export function tablaMovimientos(movs, estado, o) {
  const { ver, antes, anterior, suma, resta } = resumenPeriodo(movs, estado);
  const extra = o.extra ? '<th></th>' : '';
  const filaSaldo = (texto, s) => `<tr class="fs-saldo"><td colspan="4" class="muted">${texto}</td><td class="num nowrap"><b>${plata(s)}</b></td>${o.extra ? '<td></td>' : ''}</tr>`;
  const cuantos = movs.length && (estado.desde || estado.hasta) ? ` <span class="muted">(${ver.length})</span>` : '';
  return `<div class="c-titulo">${o.titulo}<h3>Movimientos${cuantos}</h3></div>
    ${movs.length ? `<div class="c-filtros">${htmlPeriodo(estado)}${o.pdf ? `<div class="fila cf-pdf">
      <label class="r-tilde"><input type="checkbox" data-detalle ${estado.detalle ? 'checked' : ''}> Con el detalle de cada compra</label>
      <button type="button" class="btn" data-pdf title="Los movimientos que se ven, en un PDF para imprimir o mandar">📄 PDF</button></div>` : ''}</div>` : ''}
    <div class="tabla-caja c-tabla"><table class="tabla">${ver.length ? `<thead><tr><th>Fecha</th><th>Concepto</th><th class="num">${o.suma}</th><th class="num">${o.resta}</th><th class="num">Saldo</th>${extra}</tr></thead><tbody>
      ${ver.map(x => `<tr class="${o.clase ? o.clase(x) : ''}"><td class="nowrap">${fechaAnio(x.fecha)}</td><td>${o.concepto(x)}</td>
        <td class="num nowrap">${+x.monto > 0 ? plata(x.monto) : ''}</td><td class="num ok nowrap">${+x.monto < 0 ? plata(-x.monto) : ''}</td>
        <td class="num nowrap">${plata(x.saldo)}</td>${o.extra ? `<td class="num">${o.extra(x)}</td>` : ''}</tr>`).join('')}
      ${antes ? filaSaldo('Saldo anterior', anterior) : ''}</tbody>
      ${estado.desde || estado.hasta ? `<tfoot><tr><th colspan="2">Totales del período</th><th class="num">${plata(suma)}</th><th class="num">${plata(resta)}</th>
        <th class="num">${plata(ver[0].saldo)}</th>${extra}</tr></tfoot>` : ''}`
      : `<tbody><tr><td class="muted vacio">${movs.length ? `Sin movimientos en este período.${antes ? ` El saldo era ${esc(plata(anterior))}.` : ''}` : o.vacio}</td></tr></tbody>`}</table></div>`;
}

// Lo del período: los movimientos que entran (del más nuevo al más viejo), el último de antes (`antes`) y su saldo (`anterior`),
// y lo que sumó y restó en el período. Lo usan la tabla y el PDF.
export function resumenPeriodo(movs, estado) {
  const ver = movs.filter(m => enPeriodo(m.fecha, estado));
  const antes = estado.desde ? movs.find(m => !enPeriodo(m.fecha, { desde: estado.desde, hasta: '' })) || null : null;
  const r2 = n => Math.round(n * 100) / 100;
  return { ver, antes, anterior: antes ? +antes.saldo : 0,
    suma: r2(ver.reduce((t, m) => t + Math.max(+m.monto, 0), 0)), resta: r2(ver.reduce((t, m) => t + Math.max(-m.monto, 0), 0)) };
}

// "📋 Ver movimientos" (ficha del cliente y del proveedor): baja hasta la lista y deja el foco en el período elegido.
export function irAMovimientos(caja) {
  const quieto = matchMedia('(prefers-reduced-motion: reduce)').matches;
  caja.scrollIntoView({ behavior: quieto ? 'auto' : 'smooth', block: 'start' });
  const chip = $('[data-periodo] .elegido', caja);
  if (chip) chip.focus({ preventScroll: true });
}
