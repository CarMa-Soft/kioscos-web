// Reportes (solo dueño), en dos solapas con el mismo período:
// - Plata: ventas, ganancia, devoluciones, desgloses, promociones, descuentos y recargos, mercadería valorizada y cuenta corriente (reporte, reporte_promos).
// - Mercadería: unidades y kilos, más vendidos con los días de stock y productos sin movimiento (reporte_mercaderia).
// - Ingresos y egresos: la plata que entró y salió en el período, por grupo, forma de pago y día, con PDF (reporte_flujo).
// Todos los números los calcula la base: el empleado no puede pedirlos.
import { llamar } from './base.js';
import { $, $$, esc, plata, cant, fecha, correr, tarjeta as tarjetaClic, formaVisible } from './ui.js';
import { columnas, activarGraficos } from './graficos.js';
import { verVenta } from './caja.js';
import { verRemito } from './remitos.js';
import { verRecuento } from './recuento.js';
import { pdfFlujo } from './informes_pdf.js';

const dia = d => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
const sumar = (d, n) => { const x = new Date(d); x.setDate(x.getDate() + n); return x; };
const RANGOS = {
  hoy: () => { const h = new Date(); return [h, h]; },
  ayer: () => { const a = sumar(new Date(), -1); return [a, a]; },
  semana: () => [sumar(new Date(), -6), new Date()],
  mes: () => { const h = new Date(); return [new Date(h.getFullYear(), h.getMonth(), 1), h]; },
  mes_pasado: () => { const h = new Date(); return [new Date(h.getFullYear(), h.getMonth() - 1, 1), new Date(h.getFullYear(), h.getMonth(), 0)]; },
};
// El período anterior del mismo largo, para comparar (con qué se compara y cómo se dice)
function anterior(tipo, desde, hasta) {
  const d = new Date(desde + 'T12:00'), h = new Date(hasta + 'T12:00'), n = Math.round((h - d) / 864e5) + 1;
  if (tipo === 'mes') { const a = new Date(d.getFullYear(), d.getMonth() - 1, 1), b = new Date(a.getFullYear(), a.getMonth(), Math.min(h.getDate(), new Date(a.getFullYear(), a.getMonth() + 1, 0).getDate()));
    return [dia(a), dia(b), 'los mismos días del mes pasado']; }
  if (tipo === 'mes_pasado') { const a = new Date(d.getFullYear(), d.getMonth() - 1, 1); return [dia(a), dia(new Date(a.getFullYear(), a.getMonth() + 1, 0)), 'el mes anterior']; }
  return [dia(sumar(d, -n)), dia(sumar(d, -1)), { hoy: 'ayer', ayer: 'el día anterior', semana: 'los 7 días anteriores' }[tipo] || (n === 1 ? 'el día anterior' : `los ${n} días anteriores`)];
}
// "↑ 12% vs. ayer" (verde si sube, rojo si baja; nada si antes no hubo). alReves: lo que sube es malo (la merma)
function comparar(ahora, antes, contra, alReves = false) {
  if (!(+antes > 0)) return '';
  const p = Math.round((ahora - antes) / antes * 100), bien = alReves ? p < 0 : p > 0, mal = alReves ? p > 0 : p < 0;
  return `<span class="r-cambio ${bien ? 'sube' : mal ? 'baja' : ''}" title="Antes: ${plata(antes)}">${p > 0 ? '↑' : p < 0 ? '↓' : '='} ${Math.abs(p)}% vs. ${contra}</span>`;
}
const NOMBRES = { hoy: 'Hoy', ayer: 'Ayer', semana: '7 días', mes: 'Este mes', mes_pasado: 'Mes pasado', otro: 'Elegir fechas' };

// Íconos (trazos SVG, toman el color del texto). Los estilos son los de Hoy, Caja, Productos y demás (clases c- en app.css).
const svg = d => `<svg viewBox="0 0 24 24" aria-hidden="true">${d}</svg>`;
const ICO = {
  ventas: svg('<path d="M4 4h2l2.2 10.2a1.5 1.5 0 0 0 1.5 1.2h7.6a1.5 1.5 0 0 0 1.5-1.1L20.5 8H6.8"/><circle cx="10" cy="19.5" r="1.3"/><circle cx="17" cy="19.5" r="1.3"/>'),
  recibo: svg('<path d="M6 3h12v18l-3-2-3 2-3-2-3 2z"/><path d="M9 8h6M9 12h6"/>'),
  ganancia: svg('<path d="M3.5 17.5 9 12l4 4 7.5-8"/><path d="M15 8h5.5v5.5"/>'),
  devolucion: svg('<path d="M9 14 4 9l5-5"/><path d="M4 9h10.5a5.5 5.5 0 0 1 0 11H11"/>'),
  varios: svg('<rect x="4" y="4" width="16" height="16" rx="2"/><path d="M12 8v8M8 12h8"/>'),
  calendario: svg('<rect x="3.5" y="5" width="17" height="15" rx="2"/><path d="M3.5 10h17M8 3v4M16 3v4"/>'),
  reloj: svg('<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/>'),
  tarjeta: svg('<rect x="2.5" y="5.5" width="19" height="13" rx="2"/><path d="M2.5 10h19M6.5 15h4"/>'),
  persona: svg('<circle cx="12" cy="8" r="3.6"/><path d="M5 20c.8-3.6 3.6-5.5 7-5.5s6.2 1.9 7 5.5"/>'),
  regalo: svg('<rect x="3.5" y="8" width="17" height="4" rx="1"/><path d="M5 12v8h14v-8M12 8v12M12 8c-1.5-3.5-5.5-3.5-5.5-1.2S9.5 8 12 8zM12 8c1.5-3.5 5.5-3.5 5.5-1.2S14.5 8 12 8z"/>'),
  etiqueta: svg('<path d="M3.5 12.5V4.5h8l9 9-8 8z"/><circle cx="8" cy="9" r="1.3"/>'),
  paquete: svg('<path d="m12 3 8 4.5v9L12 21l-8-4.5v-9z"/><path d="m4 7.5 8 4.5 8-4.5M12 12v9"/>'),
  porciento: svg('<path d="M19 5 5 19"/><circle cx="7" cy="7" r="2.2"/><circle cx="17" cy="17" r="2.2"/>'),
  candado: svg('<rect x="5" y="10.5" width="14" height="10" rx="2"/><path d="M8 10.5V7.5a4 4 0 0 1 8 0v3"/>'),
  plata: svg('<rect x="2.5" y="6" width="19" height="12" rx="2"/><circle cx="12" cy="12" r="2.6"/>'),
  fiado: svg('<rect x="5" y="3" width="14" height="18" rx="2"/><path d="M9 8h6M9 12h6M9 16h3"/>'),
  caja: svg('<rect x="3" y="7" width="18" height="12" rx="2"/><path d="M3 11h18M8 7V5h8v2"/>'),
  lupa: svg('<circle cx="11" cy="11" r="6.5"/><path d="m20 20-4.2-4.2"/>'),
  balanza: svg('<path d="M12 4v16M7 20h10M5 7h14"/><path d="m5 7-2.5 6a2.5 2.5 0 0 0 5 0zM19 7l-2.5 6a2.5 2.5 0 0 0 5 0z"/>'),
  menos: svg('<circle cx="12" cy="12" r="8.5"/><path d="M8 12h8"/>'),
  mas: svg('<circle cx="12" cy="12" r="8.5"/><path d="M8 12h8M12 8v8"/>'),
  salida: svg('<path d="M14 4h5v16h-5"/><path d="M10 12H3m3-3.5L2.5 12 6 15.5"/>'),
  entrada: svg('<path d="M14 4h5v16h-5"/><path d="M3 12h9m-3-3.5 3.5 3.5L9 15.5"/>'),
};
// Una tarjeta: color, ícono, título, valor y aclaración (opcional)
const tarjeta = (color, ico, etq, valor, sub = '') => `<div class="c-tarjeta ${color}"><span class="c-ico">${ico}</span><div><div class="etq">${etq}</div><div class="valor">${valor}</div>${sub ? `<div class="c-sub">${sub}</div>` : ''}</div></div>`;
const titulo = (ico, texto) => `<div class="c-titulo">${ico}<h3>${texto}</h3></div>`;
let rango = { tipo: 'hoy', desde: dia(new Date()), hasta: dia(new Date()) };
// Solapas con el mismo período: Plata (pesos), Ingresos y egresos (la plata que entró y salió), Mercadería (unidades y kilos)
// y Diferencias de stock (lo que se perdió o sobró, al costo). Cada PC recuerda la última.
const SOLAPAS = { plata: '💲 Plata', flujo: '↕️ Ingresos y egresos', mercaderia: '📦 Mercadería', diferencias: '⚖️ Diferencias de stock' };
let solapa = SOLAPAS[localStorage.getItem('reportes-solapa')] ? localStorage.getItem('reportes-solapa') : 'plata';
let ctxR = null;           // el ctx de la app (para abrir los comprobantes)
let sinDias = 30;          // "Sin movimiento": días sin ventas
let verTodos = false;      // "Más vendidos": las primeras 50 o todas

export async function pantallaReportes(vista, ctx) {
  if (ctx) ctxR = ctx;
  if (rango.tipo !== 'otro') { const [a, b] = RANGOS[rango.tipo](); rango.desde = dia(a); rango.hasta = dia(b); }
  const dias = Math.round((new Date(rango.hasta) - new Date(rango.desde)) / 864e5) + 1;
  const cuerpo = solapa === 'mercaderia' ? await solapaMercaderia(vista, dias)
    : solapa === 'diferencias' ? await solapaDiferencias(vista) : solapa === 'flujo' ? await solapaFlujo(vista, dias) : await solapaPlata(vista, dias);
  vista.innerHTML = `<div class="cabecera"><h2>Reportes</h2></div>
    <div class="chips r-solapas" role="tablist">${Object.entries(SOLAPAS).map(([k, n]) =>
      `<button class="chip ${solapa === k ? 'elegido' : ''}" role="tab" aria-selected="${solapa === k}" data-solapa="${k}">${n}</button>`).join('')}</div>
    <div class="c-filtros">
      <div class="chips" id="rangos">${Object.entries(NOMBRES).map(([k, n]) => `<button class="chip ${rango.tipo === k ? 'elegido' : ''}" data-r="${k}">${n}</button>`).join('')}</div>
      ${rango.tipo === 'otro' ? `<div class="fila r-fechas"><label>Desde <input class="input" type="date" id="desde" value="${rango.desde}"></label>
        <label>Hasta <input class="input" type="date" id="hasta" value="${rango.hasta}"></label></div>` : ''}
    </div>
    ${cuerpo.html}`;
  // el ancho de las barras se pone desde acá (la política de seguridad no deja estilos escritos en el HTML)
  $$('[data-ancho]', vista).forEach(b => { b.style.width = b.dataset.ancho + '%'; });
  cuerpo.activar?.();
  $$('[data-solapa]', vista).forEach(b => b.onclick = () => {
    solapa = b.dataset.solapa; localStorage.setItem('reportes-solapa', solapa); correr(() => pantallaReportes(vista));
  });
  $$('[data-r]', vista).forEach(b => b.onclick = () => { rango.tipo = b.dataset.r; correr(() => pantallaReportes(vista)); });
  if ($('#desde', vista)) {
    const cambiar = () => { rango.desde = $('#desde', vista).value; rango.hasta = $('#hasta', vista).value; if (rango.desde && rango.hasta) correr(() => pantallaReportes(vista)); };
    $('#desde', vista).onchange = cambiar; $('#hasta', vista).onchange = cambiar;
  }
}

// ---- Solapa Ingresos y egresos (reporte_flujo): la plata que entró y salió en el período. Saldo = ingresos − egresos del período.
async function solapaFlujo(vista, dias) {
  const r = await llamar('reporte_flujo', { p_desde: rango.desde, p_hasta: rango.hasta });
  const ti = +r.total_ingresos, te = +r.total_egresos, saldo = ti - te;
  const conSigno = n => (n < 0 ? '-' : '') + plata(Math.abs(n));
  const grupos = (xs, total) => xs.length ? `<div class="tabla-caja c-tabla"><table class="tabla"><thead><tr><th>Grupo</th><th class="num">Total</th></tr></thead><tbody>
    ${xs.map(x => `<tr><td>${esc(x.grupo)} <span class="muted chico">(${x.cantidad})</span></td><td class="num">${plata(x.total)}</td></tr>`).join('')}</tbody>
    <tfoot><tr><td><b>Total</b></td><td class="num"><b>${plata(total)}</b></td></tr></tfoot></table></div>` : '<p class="muted">Nada en este período.</p>';
  let acum = 0;
  const VER = 200, movs = r.movimientos;
  const html = `
    <div class="c-tarjetas r-tarjetas">
      ${tarjeta('verde', ICO.entrada, 'Ingresos', plata(ti), `${r.ingresos.reduce((s, x) => s + +x.cantidad, 0)} movimientos`)}
      ${tarjeta('naranja', ICO.salida, 'Egresos', plata(te), +r.fuera_de_caja ? `incluye ${plata(r.fuera_de_caja)} pagado fuera de la caja` : 'todo con la caja')}
      ${tarjeta(saldo < -0.004 ? 'rojo' : 'azul', ICO.plata, 'Saldo del período', conSigno(saldo), 'ingresos menos egresos')}
    </div>
    <div class="fila r-flujo-pie"><p class="muted chico crece">El saldo es lo que entró menos lo que salió en estas fechas (no lo que hay en la caja o el banco).
      Las ventas a cuenta corriente cuentan cuando se cobran, las compras a cuenta de un proveedor cuando se pagan, y el retiro del cierre no es un egreso.</p>
      <button class="btn" id="flujo-pdf" title="Este reporte en una hoja A4">📄 PDF</button></div>
    <div class="dos-columnas">
      <div>${titulo(ICO.entrada, 'Ingresos')}${grupos(r.ingresos, ti)}</div>
      <div>${titulo(ICO.salida, 'Egresos')}${grupos(r.egresos, te)}</div>
    </div>
    ${titulo(ICO.tarjeta, 'Por forma de pago')}${tabla(['Forma', 'Ingresos', 'Egresos', 'Saldo'], r.por_forma.map(x => [esc(formaVisible(x.forma)), plata(x.ingresos), plata(x.egresos), conSigno(x.ingresos - x.egresos)]))}
    ${dias > 1 ? `${titulo(ICO.calendario, 'Por día')}${tabla(['Día', 'Ingresos', 'Egresos', 'Saldo del día', 'Acumulado'],
      r.por_dia.map(x => { acum += x.ingresos - x.egresos; return [`${new Date(x.dia + 'T12:00').toLocaleDateString('es-AR', { weekday: 'short' })} ${fechaCorta(x.dia)}`,
        plata(x.ingresos), plata(x.egresos), conSigno(x.ingresos - x.egresos), `<b>${conSigno(acum)}</b>`]; }))}` : ''}
    ${titulo(ICO.lupa, 'Movimientos')}<p class="muted chico r-ayuda">Todos menos las ventas (esas van sumadas por día y por forma de pago).${movs.length > VER ? ` Se ven los primeros ${VER} de ${r.movimientos_total}: el PDF los trae todos.` : ''}</p>
    ${movs.length ? `<div class="tabla-caja c-tabla"><table class="tabla"><thead><tr><th>Fecha</th><th>Movimiento</th><th>Forma</th><th class="num">Ingreso</th><th class="num">Egreso</th></tr></thead><tbody>
      ${movs.slice(0, VER).map(x => `<tr><td class="nowrap">${fecha(x.fecha)}</td><td>${esc(x.concepto)}<div class="muted chico">${esc(x.grupo)}${x.de_caja ? '' : ' · fuera de la caja'}</div></td>
        <td>${esc(formaVisible(x.forma))}</td><td class="num">${x.tipo === 'ingreso' ? plata(x.monto) : ''}</td><td class="num">${x.tipo === 'egreso' ? plata(x.monto) : ''}</td></tr>`).join('')}</tbody></table></div>`
      : '<p class="muted">Sin movimientos en este período (aparte de las ventas).</p>'}`;
  return { html, activar: () => { $('#flujo-pdf', vista).onclick = () => correr(() => pdfFlujo(r, ctxR, rango.tipo === 'otro' ? '' : NOMBRES[rango.tipo])); } };
}

// ---- Solapa Plata: lo de siempre (reporte y reporte_promos)
async function solapaPlata(vista, dias) {
  const [pd, ph, contra] = anterior(rango.tipo, rango.desde, rango.hasta);
  const [r, a, promos] = await Promise.all([llamar('reporte', { p_desde: rango.desde, p_hasta: rango.hasta }),
    llamar('reporte', { p_desde: pd, p_hasta: ph }).catch(() => null),   // si falla la comparación, se muestra igual sin ella
    llamar('reporte_promos', { p_desde: rango.desde, p_hasta: rango.hasta }).catch(() => null)]);   // las promociones (aparte de reporte)
  const gananciaAnt = a ? +a.total - +a.costo : 0;
  const total = +r.total, costo = +r.costo, ganancia = total - costo;
  const margen = total > 0 ? ganancia / total * 100 : 0;
  const nDev = +r.devoluciones.cantidad;
  const html = `
    <div class="c-tarjetas r-tarjetas">
      ${tarjeta('verde', ICO.ventas, 'Ventas', plata(total), `${r.tickets} venta${r.tickets === 1 ? '' : 's'}${dias > 1 ? ` · ${plata(total / dias)} por día` : ''}${a ? '<br>' + comparar(total, +a.total, contra) : ''}`)}
      ${tarjeta('violeta', ICO.recibo, 'Ticket promedio', plata(r.tickets ? +r.vendido / r.tickets : 0), a ? comparar(r.tickets ? +r.vendido / r.tickets : 0, a.tickets ? +a.vendido / a.tickets : 0, contra) : '')}
      ${tarjeta('azul', ICO.ganancia, 'Ganancia bruta', plata(ganancia), `margen ${margen.toFixed(1)}% · costo ${plata(costo)}${a ? '<br>' + comparar(ganancia, gananciaAnt, contra) : ''}`)}
      ${tarjeta(nDev ? 'naranja' : 'gris', ICO.devolucion, 'Devoluciones', plata(r.devoluciones.total),
        `${nDev === 1 ? '1 devolución' : nDev + ' devoluciones'}${+r.devoluciones.perdidas ? ` · pérdida ${plata(r.devoluciones.perdidas)} (no volvió al stock)` : ''}`)}
      ${+r.varios?.importe ? tarjeta('gris', ICO.varios, 'Vendido como Varios', plata(r.varios.importe),
        `${r.varios.renglones} renglón${+r.varios.renglones === 1 ? '' : 'es'} sin producto: no pasan por el stock`) : ''}
    </div>
    ${dias > 1 && dias <= 93 && r.por_dia.length ? `${titulo(ICO.calendario, 'Por día')}<p class="muted chico r-ayuda">Tocá un día para ver solo ese día.</p><div id="r-por-dia">${columnas(diasDe(r))}</div>` : ''}
    ${r.por_hora.length ? `${titulo(ICO.reloj, 'Por hora')}<div id="r-por-hora">${columnas(horasDe(r), { alto: 150 })}</div>` : ''}
    <div class="dos-columnas">
      <div>${titulo(ICO.tarjeta, 'Por forma de pago')}${tabla(['Forma', 'Total'], r.por_forma.map(x => [esc(formaVisible(x.forma)), plata(x.total)]))}</div>
      <div>${titulo(ICO.persona, 'Por vendedor')}${tabla(['Vendedor', 'Total'], r.por_usuario.map(x => [esc(x.nombre), plata(x.total)]))}</div>
    </div>
    ${titulo(ICO.etiqueta, 'Por categoría')}${tabla(['Categoría', 'Vendido', 'Costo', 'Ganancia'], r.por_categoria.map(x => [esc(x.categoria), plata(x.importe), plata(x.costo), plata(x.importe - x.costo)]))}
    ${titulo(ICO.paquete, 'Productos que más plata dejaron')}<p class="muted chico r-ayuda">Las cantidades están en la solapa Mercadería.</p>
    ${tabla(['Producto', 'Vendido', 'Ganancia', 'Margen'], r.productos.slice(0, 50).map(x => [esc(x.nombre), plata(x.importe), plata(x.importe - x.costo),
      +x.importe > 0 ? `${((x.importe - x.costo) / x.importe * 100).toFixed(1)}%` : '—']))}
    ${titulo(ICO.porciento, 'Descuentos y recargos')}
    <div class="c-tarjetas r-tarjetas">
      ${promos ? tarjeta(+promos.total ? 'violeta' : 'gris', ICO.regalo, 'Promociones', plata(promos.total), +promos.ventas ? `en ${promos.ventas} venta${promos.ventas === 1 ? '' : 's'}` : 'ninguna en el período') : ''}
      ${tarjeta(+r.descuentos.general ? 'naranja' : 'gris', ICO.porciento, 'Descuento general', plata(r.descuentos.general))}
      ${tarjeta(+r.descuentos.renglones ? 'naranja' : 'gris', ICO.etiqueta, 'Rebajado en renglones', plata(r.descuentos.renglones))}
      ${tarjeta(+r.descuentos.ventas_con_descuento ? 'naranja' : 'gris', ICO.candado, 'Ventas con descuento', r.descuentos.ventas_con_descuento, `${r.descuentos.autorizadas} autorizada(s) por un dueño`)}
      ${tarjeta(+r.descuentos.recargo ? 'verde' : 'gris', ICO.tarjeta, 'Recargos cobrados', plata(r.descuentos.recargo), r.recargos_por_forma.map(x => `${esc(formaVisible(x.forma))} ${plata(x.recargo)}`).join(' · '))}
    </div>
    ${promos?.por_promo.length ? `${titulo(ICO.regalo, 'Promociones')}${tabla(['Promoción', 'Ventas', 'Unidades con descuento', 'Descontado'], promos.por_promo.map(x => [esc(x.nombre), x.ventas, cant(x.unidades), plata(x.descuento)]))}` : ''}
    ${r.descuentos_por_usuario.length ? `${titulo(ICO.persona, 'Descuentos por vendedor')}${tabla(['Vendedor', 'Ventas', 'General', 'Renglones'], r.descuentos_por_usuario.map(x => [esc(x.nombre), x.ventas, plata(x.general), plata(x.renglones)]))}` : ''}
    ${r.autorizaciones.length ? `${titulo(ICO.candado, 'Descuentos autorizados')}${tabla(['Venta', 'Fecha', 'Vendió', 'Autorizó', 'Descuento'], r.autorizaciones.map(x => [`#${x.numero}`, fecha(x.fecha), esc(x.vendio), esc(x.autorizo), plata(x.descuento)]))}` : ''}
    ${titulo(ICO.caja, 'Hoy')}
    <div class="c-tarjetas r-tarjetas">
      ${tarjeta('azul', ICO.plata, 'Mercadería valorizada al costo', plata(r.mercaderia.costo))}
      ${tarjeta('verde', ICO.paquete, 'Mercadería a precio de venta', plata(r.mercaderia.venta))}
      ${tarjeta(+r.fiado_pendiente > 0.004 ? 'rojo' : 'gris', ICO.fiado, 'Cuenta corriente a cobrar', plata(r.fiado_pendiente))}
    </div>`;
  // el gráfico por día: tocar un día lo abre solo (como 'Elegir fechas' con ese día); el por hora solo muestra el detalle
  const activar = () => {
    if ($('#r-por-dia', vista)) activarGraficos($('#r-por-dia', vista), k => { const d = diasDe(r)[k]; rango = { tipo: 'otro', desde: d.dia, hasta: d.dia }; correr(() => pantallaReportes(vista)); });
    if ($('#r-por-hora', vista)) activarGraficos($('#r-por-hora', vista));
  };
  return { html, activar };
}

// ---- Solapa Diferencias de stock (reporte_diferencias): faltantes y sobrantes de los AJ, salidas y entradas, y lo devuelto que
// no volvió al stock, todo al costo guardado en cada comprobante (sin los anulados). Compara la merma con el período anterior.
const TIPO_DIF = { recuento: 'Recuento', ajuste: 'Ajuste', salida: 'Salida', entrada: 'Entrada', devolucion: 'Devolución' };
const conSigno = v => `<span class="${+v < 0 ? 'mal' : +v > 0 ? 'ok' : ''}">${+v > 0 ? '+' : ''}${plata(v)}</span>`;
async function solapaDiferencias(vista) {
  const [pd, ph, contra] = anterior(rango.tipo, rango.desde, rango.hasta);
  const [r, a] = await Promise.all([llamar('reporte_diferencias', { p_desde: rango.desde, p_hasta: rango.hasta }),
    llamar('reporte_diferencias', { p_desde: pd, p_hasta: ph }).catch(() => null)]);   // si falla la comparación, se muestra igual
  const merma = +r.merma, cv = +r.costo_vendido, neto = +r.sobrante - +r.faltante;
  const pct = cv > 0 ? (merma / cv * 100).toLocaleString('es-AR', { maximumFractionDigits: 1 }) : null;
  const cuantos = (n, uno, varios) => +n === 1 ? `1 ${uno}` : `${n} ${varios}`;
  const html = `
    <p class="muted chico r-ayuda">Lo que se perdió o sobró de mercadería sin venderse ni comprarse, al costo de cada comprobante: ajustes y recuentos
      (AJ), salidas (RE), entradas (RI) y lo devuelto por clientes que no volvió al stock. Los anulados no cuentan.</p>
    <div class="c-tarjetas r-tarjetas">
      ${tarjeta(merma > 0.004 ? 'rojo' : merma < -0.004 ? 'verde' : 'gris', ICO.balanza, merma < -0.004 ? 'Sobró en total' : 'Merma total', plata(Math.abs(merma)),
        `${pct !== null && merma > 0.004 ? `${pct}% del costo de lo vendido (${plata(cv)})` : cv > 0 ? `costo de lo vendido: ${plata(cv)}` : 'sin ventas en el período'}${a ? '<br>' + comparar(merma, +a.merma, contra, true) : ''}`)}
      ${tarjeta(+r.faltante ? 'rojo' : 'gris', ICO.menos, 'Faltante en ajustes', plata(r.faltante), cuantos(r.ajustes, 'ajuste o recuento (AJ)', 'ajustes y recuentos (AJ)'))}
      ${tarjeta(+r.sobrante ? 'verde' : 'gris', ICO.mas, 'Sobrante en ajustes', plata(r.sobrante), `neto de los ajustes: ${conSigno(neto)}`)}
      ${tarjeta(+r.salidas ? 'naranja' : 'gris', ICO.salida, 'Salidas de mercadería', plata(r.salidas), cuantos(r.n_salidas, 'salida (RE)', 'salidas (RE)'))}
      ${tarjeta(+r.entradas ? 'azul' : 'gris', ICO.entrada, 'Entradas sin compra', plata(r.entradas), cuantos(r.n_entradas, 'entrada (RI)', 'entradas (RI)'))}
      ${tarjeta(+r.devoluciones ? 'naranja' : 'gris', ICO.devolucion, 'Devuelto que no volvió al stock', plata(r.devoluciones), cuantos(r.n_devoluciones, 'devolución', 'devoluciones'))}
    </div>
    ${!r.comprobantes.length ? '<p class="muted">No hubo ajustes, entradas, salidas ni devoluciones con pérdida en este período.</p>' : `
    ${titulo(ICO.etiqueta, 'Por motivo')}${tabla(['Motivo', 'Tipo', 'Comprobantes', 'Valor al costo'], r.por_motivo.map(x => [esc(x.motivo || '—'), TIPO_DIF[x.tipo] || esc(x.tipo), x.veces, conSigno(x.valor)]))}
    <div class="dos-columnas">
      <div>${titulo(ICO.paquete, 'Por categoría')}${tabla(['Categoría', 'Valor al costo'], r.por_categoria.map(x => [esc(x.categoria), conSigno(x.valor)]))}</div>
      <div>${titulo(ICO.persona, 'Por usuario')}${tabla(['Quién lo hizo', 'Comprobantes', 'Valor al costo'], r.por_usuario.map(x => [esc(x.nombre || '—'), x.veces, conSigno(x.valor)]))}</div>
    </div>
    ${titulo(ICO.paquete, 'Productos con más diferencia')}<p class="muted chico r-ayuda">Primero los que más se perdieron. "Veces": en cuántos comprobantes aparece; uno que se corrige seguido conviene mirarlo.</p>
    ${tabla(['Producto', 'Veces', 'Cantidad', 'Faltó o salió', 'Sobró o entró', 'Neto'], r.por_producto.slice(0, 50).map(x =>
      [esc(x.nombre), x.veces, `${+x.cantidad > 0 ? '+' : ''}${cant(x.cantidad)}`, +x.faltante ? plata(x.faltante) : '—', +x.sobrante ? plata(x.sobrante) : '—', conSigno(x.valor)]))}
    ${titulo(ICO.recibo, 'Comprobantes')}<p class="muted chico r-ayuda">Tocá uno para verlo.</p>
    <div class="tabla-caja c-tabla"><table class="tabla"><thead><tr><th>Comprobante</th><th>Fecha</th><th>Motivo</th><th>Quién</th><th class="num">Productos</th><th class="num">Valor al costo</th></tr></thead>
      <tbody>${r.comprobantes.map((x, k) => `<tr class="clic" tabindex="0" data-comp="${k}"><td>${TIPO_DIF[x.tipo] || ''} ${esc(x.etiqueta)}</td><td>${fecha(x.fecha)}</td>
        <td>${esc(x.motivo || '—')}</td><td>${esc(x.usuario || '—')}</td><td class="num">${x.productos}</td><td class="num">${conSigno(x.valor)}</td></tr>`).join('')}</tbody></table></div>`}`;
  // cada comprobante se abre con su detalle (la devolución, desde su venta); si se anula algo, se vuelve a armar el reporte
  const activar = () => $$('[data-comp]', vista).forEach(tr => {
    const x = r.comprobantes[+tr.dataset.comp], otraVez = () => correr(() => pantallaReportes(vista));
    const abrir = () => x.tipo === 'devolucion' ? verVenta(x.id, ctxR, otraVez)
      : x.tipo === 'salida' || x.tipo === 'entrada' ? verRemito(x.id, { ...ctxR, recargar: otraVez }) : verRecuento(x.id, ctxR, otraVez);
    tr.onclick = abrir;
    tr.onkeydown = e => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); abrir(); } };
  });
  return { html, activar };
}

// ---- Solapa Mercadería: unidades y kilos (reporte_mercaderia). Sin comparación con el período anterior.
const conUnidad = (n, porPeso) => cant(n) + (porPeso ? ' kg' : '');
const unoDecimal = n => (+n).toLocaleString('es-AR', { maximumFractionDigits: 1 });
// Más vendidos: se ordena con un clic en el título de la columna (otro clic invierte) y se puede ver solo lo que se acaba pronto
let ordenMV = { col: 'cantidad', asc: false };
let seAcaban = false;      // solo los que se acaban en 7 días o menos
// Filtros de Más vendidos ('' = todos, 'sin' = sin categoría / proveedor / marca). Siguen puestos al cambiar el período.
// bajoMin: solo los que tienen mínimo y están en él o debajo (los que Pedidos propone por el mínimo); bajas: mostrar los dados de baja
const SIN_FILTROS = { texto: '', categoria: '', proveedor: '', marca: '', bajoMin: false, bajas: false };
const fMV = { ...SIN_FILTROS };
const bajoMinimo = x => +x.stock_min > 0 && +x.stock <= +x.stock_min;
const sinAcentos = s => String(s ?? '').toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '');
const claveMarca = x => sinAcentos(x.marca).replace(/\s+/g, ' ').trim();   // "COCA COLA" = "Coca Cola"
// Las opciones de cada filtro salen de los productos de la lista (solo lo que se vendió en el período)
function opciones(lista, clave, nombre) {
  const de = new Map();
  lista.forEach(x => { const k = clave(x); if (k !== '' && k != null && !de.has(String(k))) de.set(String(k), nombre(x)); });
  return [...de].sort((a, b) => a[1].localeCompare(b[1], 'es'));
}
function selectFiltro(id, todos, sinTexto, ops, hayVacios) {
  return `<select class="input p-select" data-f="${id}" aria-label="${todos}"><option value="">${todos}</option>
    ${ops.map(([k, n]) => `<option value="${esc(k)}" ${fMV[id] === k ? 'selected' : ''}>${esc(n)}</option>`).join('')}
    ${hayVacios ? `<option value="sin" ${fMV[id] === 'sin' ? 'selected' : ''}>${sinTexto}</option>` : ''}</select>`;
}
const FILTRO_MV = {
  categoria: x => x.categoria_id == null ? 'sin' : String(x.categoria_id),
  proveedor: x => x.proveedor_id == null ? 'sin' : String(x.proveedor_id),
  marca: x => claveMarca(x) || 'sin',
};
function pasaFiltros(x) {
  const palabras = sinAcentos(fMV.texto).split(/\s+/).filter(Boolean);
  return (fMV.bajas || x.activo) && (!fMV.bajoMin || bajoMinimo(x))
    && palabras.every(w => sinAcentos(`${x.nombre} ${x.marca || ''} ${x.codigo || ''}`).includes(w))
    && Object.entries(FILTRO_MV).every(([k, f]) => !fMV[k] || f(x) === fMV[k]);
}
const hayFiltros = () => !!(fMV.texto.trim() || fMV.categoria || fMV.proveedor || fMV.marca || fMV.bajoMin || fMV.bajas);
const PRONTO = 7;
const diasDeStock = x => +x.stock <= 0 ? 0 : +x.dias_stock;   // sin stock = 0 (lo primero que hay que reponer)
const COLS_MV = [['nombre', 'Producto', ''], ['cantidad', 'Vendido', 'num'], ['por_dia', 'Por día', 'num'], ['stock', 'Stock', 'num'], ['dias', 'Días de stock', 'num']];
const VALOR_MV = { nombre: x => x.nombre.toLowerCase(), cantidad: x => +x.cantidad, por_dia: x => +x.por_dia, stock: x => +x.stock, dias: diasDeStock };
// Cuánto dura el stock al ritmo de venta del período, en días enteros (hacia abajo): rojo hasta 3, amarillo hasta 7
// (el texto, el color y el chip "Se acaban en 7 días" usan los mismos días enteros)
const diasEnteros = x => Math.floor(diasDeStock(x));
function diasStock(x) {
  const n = diasEnteros(x);
  if (+x.stock <= 0) return '<span class="etiqueta alerta">sin stock</span>';
  if (n > 365) return '<span class="muted">más de un año</span>';
  const texto = n < 1 ? 'menos de 1 día' : n === 1 ? '1 día' : `${n} días`;
  return n <= 3 ? `<span class="etiqueta alerta">${texto}</span>` : n <= PRONTO ? `<span class="etiqueta pendiente">${texto}</span>` : texto;
}
async function solapaMercaderia(vista, dias) {
  const m = await llamar('reporte_mercaderia', { p_desde: rango.desde, p_hasta: rango.hasta, p_sin_dias: sinDias });
  const tickets = +m.tickets, mv = m.mas_vendidos;
  const cats = opciones(mv, x => x.categoria_id, x => x.categoria), provs = opciones(mv, x => x.proveedor_id, x => x.proveedor);
  const marcas = opciones(mv, claveMarca, x => x.marca.trim());
  // un filtro elegido que en este período ya no está (otro período, otros productos) se suelta
  [['categoria', cats], ['proveedor', provs], ['marca', marcas]].forEach(([k, ops]) => {
    if (fMV[k] && fMV[k] !== 'sin' && !ops.some(([v]) => v === fMV[k])) fMV[k] = '';
  });
  if (!mv.some(x => +x.stock_min > 0)) fMV.bajoMin = false;   // sin la tilde a la vista, no puede quedar puesta
  const html = `
    <div class="c-tarjetas r-tarjetas">
      ${tarjeta(+m.unidades || +m.kilos ? 'verde' : 'gris', ICO.paquete, 'Unidades vendidas', cant(m.unidades),
        [+m.kilos ? `y ${cant(m.kilos)} kg por peso` : '', dias > 1 ? `${unoDecimal(m.unidades / dias)} por día` : ''].filter(Boolean).join(' · '))}
      ${tarjeta(+m.productos_distintos ? 'azul' : 'gris', ICO.etiqueta, 'Productos distintos', cant(m.productos_distintos), 'se vendió al menos uno de cada uno')}
      ${tarjeta(tickets ? 'violeta' : 'gris', ICO.recibo, 'Artículos por venta', tickets ? unoDecimal(m.articulos / tickets) : '—',
        `en ${tickets} venta${tickets === 1 ? '' : 's'} · lo pesado cuenta como 1`)}
      <div id="r-t-quietos"></div>
    </div>
    ${titulo(ICO.ganancia, 'Más vendidos')}
    <p class="muted chico r-ayuda">Restadas las devoluciones. <b>Días de stock</b>: cuánto dura lo que hay al ritmo de venta del período.
      ${dias < 7 ? 'Con pocos días el ritmo es aproximado: mirá 7 días o el mes.' : ''} Tocá el título de una columna para ordenar.</p>
    ${mv.length ? `<div class="c-filtros r-filtros-mv">
      <label class="c-buscar">${ICO.lupa}<input id="r-f-texto" placeholder="Buscar producto, marca o código…" value="${esc(fMV.texto)}" autocomplete="off"></label>
      ${selectFiltro('categoria', 'Todas las categorías', 'Sin categoría', cats, mv.some(x => x.categoria_id == null))}
      ${selectFiltro('proveedor', 'Todos los proveedores', 'Sin proveedor', provs, mv.some(x => x.proveedor_id == null))}
      ${marcas.length ? selectFiltro('marca', 'Todas las marcas', 'Sin marca', marcas, mv.some(x => !claveMarca(x))) : ''}
      <div class="chips"><button class="chip ${seAcaban ? '' : 'elegido'}" data-acaban="0">Todos <span class="c-cuenta" id="r-n-todos"></span></button>
        <button class="chip ${seAcaban ? 'elegido' : ''}" data-acaban="1">Se acaban en ${PRONTO} días <span class="c-cuenta" id="r-n-pronto"></span></button></div>
      ${mv.some(x => +x.stock_min > 0) ? `<label class="r-tilde" title="Stock igual o menor al mínimo cargado en el producto">
        <input type="checkbox" data-t="bajoMin" ${fMV.bajoMin ? 'checked' : ''}> Bajo el mínimo</label>` : ''}
      ${mv.some(x => !x.activo) ? `<label class="r-tilde"><input type="checkbox" data-t="bajas" ${fMV.bajas ? 'checked' : ''}> Mostrar dados de baja
        <span class="c-cuenta">${mv.filter(x => !x.activo).length}</span></label>` : ''}
      <button class="link" id="r-f-limpiar" hidden>Quitar filtros</button>
    </div>` : ''}
    <div id="r-mas-vendidos"></div>
    <div class="r-titulo-fila" id="r-quietos">${titulo(ICO.reloj, 'Sin movimiento')}
      <div class="fila r-sin-dias"><span class="muted chico">Con stock y sin ventas en los últimos</span>
        <div class="chips">${[30, 60, 90].map(n => `<button class="chip ${sinDias === n ? 'elegido' : ''}" data-sin="${n}">${n} días</button>`).join('')}</div></div></div>
    <p class="muted chico r-ayuda">No sigue el período de arriba: mira la última venta de cada producto hasta hoy. No entran los productos cargados hace menos
      de <span id="r-sin-n">${sinDias}</span> días ni los "a revisar".</p>
    <div id="r-quietos-lista"></div>`;

  // Más vendidos: se vuelve a pintar solo la tabla (ordenar y filtrar no piden nada a la base)
  function pintarVendidos() {
    const v = VALOR_MV[ordenMV.col], dir = ordenMV.asc ? 1 : -1;
    const filtrados = mv.filter(pasaFiltros), pronto = filtrados.filter(x => diasEnteros(x) <= PRONTO);
    const ver = (seAcaban ? pronto : filtrados)
      .sort((a, b) => { const p = v(a), q = v(b); return (p < q ? -1 : p > q ? 1 : 0) * dir || +b.cantidad - +a.cantidad; });
    const lista = verTodos || seAcaban || hayFiltros() ? ver : ver.slice(0, 50);
    if ($('#r-n-todos', vista)) { $('#r-n-todos', vista).textContent = filtrados.length; $('#r-n-pronto', vista).textContent = pronto.length; }
    if ($('#r-f-limpiar', vista)) $('#r-f-limpiar', vista).hidden = !hayFiltros();
    const caja = $('#r-mas-vendidos', vista);
    caja.innerHTML = !ver.length ? `<p class="muted">${!mv.length ? 'Sin datos en este período.' : seAcaban && filtrados.length
        ? `Ninguno se acaba en ${PRONTO} días a este ritmo.` : 'Ningún producto coincide con los filtros.'}</p>`
      : `<div class="tabla-caja c-tabla"><table class="tabla"><thead><tr>${COLS_MV.map(([col, nombre, cl]) => `<th class="${cl}">
          <button class="p-orden ${ordenMV.col === col ? 'activo' : ''}" data-orden="${col}">${nombre}
          <span aria-hidden="true">${ordenMV.col === col ? (ordenMV.asc ? '▲' : '▼') : '↕'}</span></button></th>`).join('')}</tr></thead>
        <tbody>${lista.map(x => `<tr><td>${esc(x.nombre)}${x.activo ? '' : ' <span class="muted chico">(dado de baja)</span>'}</td>
          <td class="num">${conUnidad(x.cantidad, x.por_peso)}</td><td class="num">${unoDecimal(x.por_dia)}${x.por_peso ? ' kg' : ''}</td>
          <td class="num">${conUnidad(x.stock, x.por_peso)}${+x.stock_min > 0
            ? `<div class="chico ${bajoMinimo(x) ? 'r-bajo-min' : 'muted'}">mín. ${conUnidad(x.stock_min, x.por_peso)}</div>` : ''}</td>
          <td class="num">${diasStock(x)}</td></tr>`).join('')}</tbody></table></div>
        ${lista.length < ver.length ? `<p><button class="btn" id="r-ver-todos">Ver los ${ver.length}</button></p>` : ''}`;
    $$('[data-orden]', caja).forEach(b => b.onclick = () => {
      const col = b.dataset.orden;
      // la primera vez: el nombre de la A a la Z, los días de stock de menos a más (lo que se acaba primero), lo demás de más a menos
      ordenMV = ordenMV.col === col ? { col, asc: !ordenMV.asc } : { col, asc: col === 'nombre' || col === 'dias' };
      pintarVendidos();
    });
    const todos = $('#r-ver-todos', caja);
    if (todos) todos.onclick = () => { verTodos = true; pintarVendidos(); };
  }

  // Sin movimiento: la tarjeta de arriba (lleva a la lista) y la lista; cambiar los días pide solo esto otra vez
  function pintarQuietos(sm) {
    $('#r-t-quietos', vista).outerHTML = tarjeta(+sm.cantidad ? 'naranja' : 'gris', ICO.reloj, 'Sin movimiento',
      `${cant(sm.cantidad)} producto${+sm.cantidad === 1 ? '' : 's'}`, `${plata(sm.costo)} al costo · con stock y sin ventas en ${sinDias} días`)
      .replace('<div class="c-tarjeta', '<div id="r-t-quietos" class="c-tarjeta');
    tarjetaClic($('#r-t-quietos', vista), () => $('#r-quietos', vista).scrollIntoView({
      behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth', block: 'start' }));
    $('#r-sin-n', vista).textContent = sinDias;
    $$('[data-sin]', vista).forEach(b => b.classList.toggle('elegido', +b.dataset.sin === sinDias));
    $('#r-quietos-lista', vista).innerHTML = `<p class="r-quietos-total"><b>${cant(sm.cantidad)} producto${+sm.cantidad === 1 ? '' : 's'}</b>
        · ${plata(sm.costo)} parados al costo</p>
      ${tabla(['Producto', 'Stock', 'Al costo', 'Última venta'], sm.productos.map(x => [esc(x.nombre), conUnidad(x.stock, x.por_peso), plata(x.costo),
        x.ultima_venta ? new Date(x.ultima_venta).toLocaleDateString('es-AR') : 'nunca']))}
      ${+sm.cantidad > sm.productos.length ? `<p class="muted chico">Se muestran los ${sm.productos.length} con más plata inmovilizada.</p>` : ''}`;
  }

  const activar = () => {
    pintarVendidos();
    pintarQuietos(m.sin_movimiento);
    $$('[data-acaban]', vista).forEach(b => b.onclick = () => {
      seAcaban = b.dataset.acaban === '1';
      $$('[data-acaban]', vista).forEach(c => c.classList.toggle('elegido', c === b));
      if (seAcaban) ordenMV = { col: 'dias', asc: true };   // lo que se acaba primero, arriba
      pintarVendidos();
    });
    // los filtros repintan solo la tabla (el buscador no pierde el foco)
    const texto = $('#r-f-texto', vista);
    if (texto) texto.oninput = () => { fMV.texto = texto.value; pintarVendidos(); };
    $$('[data-f]', vista).forEach(s => s.onchange = () => { fMV[s.dataset.f] = s.value; pintarVendidos(); });
    $$('[data-t]', vista).forEach(t => t.onchange = () => { fMV[t.dataset.t] = t.checked; pintarVendidos(); });
    const limpiar = $('#r-f-limpiar', vista);
    if (limpiar) limpiar.onclick = () => {
      Object.assign(fMV, SIN_FILTROS);
      texto.value = ''; $$('[data-f]', vista).forEach(s => { s.value = ''; }); $$('[data-t]', vista).forEach(t => { t.checked = false; });
      pintarVendidos();
    };
    // cambiar los días pide de nuevo el reporte, pero pinta solo la tarjeta y la lista: la pantalla queda donde estaba
    $$('[data-sin]', vista).forEach(b => b.onclick = () => correr(async () => {
      sinDias = +b.dataset.sin;
      const r = await llamar('reporte_mercaderia', { p_desde: rango.desde, p_hasta: rango.hasta, p_sin_dias: sinDias });
      pintarQuietos(r.sin_movimiento);
    }));
  };
  return { html, activar };
}

const fechaCorta = d => new Date(d + 'T12:00').toLocaleDateString('es-AR', { day: '2-digit', month: '2-digit' });
// Cada día del período (los que no vendieron, en cero) y cada hora entre la primera y la última con ventas
function diasDe(r) {
  const de = Object.fromEntries(r.por_dia.map(x => [x.dia, +x.total])), filas = [];
  for (let d = new Date(r.desde + 'T12:00'); dia(d) <= r.hasta; d = sumar(d, 1)) {
    const k = dia(d);
    filas.push({ dia: k, etq: fechaCorta(k), valor: de[k] || 0, detalle: `${d.toLocaleDateString('es-AR', { weekday: 'long' })} ${fechaCorta(k)}` });
  }
  return filas;
}
function horasDe(r) {
  const de = Object.fromEntries(r.por_hora.map(x => [+x.hora, +x.total])), hs = r.por_hora.map(x => +x.hora), filas = [];
  for (let h = Math.min(...hs); h <= Math.max(...hs); h++) filas.push({ etq: h + ' hs', valor: de[h] || 0, detalle: `De ${h} a ${h + 1} hs` });
  return filas;
}
function tabla(titulos, filas) {
  if (!filas.length) return '<p class="muted">Sin datos en este período.</p>';
  return `<div class="tabla-caja c-tabla"><table class="tabla"><thead><tr>${titulos.map((t, k) => `<th class="${k ? 'num' : ''}">${t}</th>`).join('')}</tr></thead>
    <tbody>${filas.map(f => `<tr>${f.map((c, k) => `<td class="${k ? 'num' : ''}">${c}</td>`).join('')}</tr>`).join('')}</tbody></table></div>`;
}
