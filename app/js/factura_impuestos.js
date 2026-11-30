// Impuestos de los productos (IVA e impuestos internos), para la factura electrónica A y B. Solo el dueño de un negocio con el módulo
// factura_electronica que sea responsable inscripto: para los demás no aparece nada. Se ponen en la ficha de cada producto o a muchos
// a la vez (Productos → Impuestos). Lo que queda sin definir usa el valor del negocio.
import { llamar } from './base.js';
import * as cat from './catalogo.js';
import { $, $$, esc, plata, dia, numero, aviso, correr, modal } from './ui.js';

// Las alícuotas vienen de la base (fe_alicuotas): las mantiene CarMa-Soft
let ALICUOTAS = [], IVA = {};
function tomarAlicuotas(r) { ALICUOTAS = r.alicuotas; IVA = Object.fromEntries(r.alicuotas.map(a => [a.codigo, a.nombre])); return r; }
const norm = s => String(s ?? '').toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '');
const num = n => String(+n).replace('.', ',');
const textoInternos = x => !x?.internos_tipo ? '' : x.internos_tipo === 'pct' ? `${num(x.internos)}% del precio` : `${plata(x.internos)} por unidad`;
const opcionesIva = (elegida, sinDefinir) => `${sinDefinir ? `<option value="" ${elegida ? '' : 'selected'}>${esc(sinDefinir)}</option>` : ''}${ALICUOTAS.filter(a => a.ofrecer || a.codigo === elegida).map(a => `<option value="${esc(a.codigo)}" ${a.codigo === elegida ? 'selected' : ''}>${esc(a.nombre)}${a.ofrecer ? '' : ' (no va más)'}</option>`).join('')}`;
const camposInternos = x => `<label class="crece">Impuestos internos incluidos en el precio<select class="input" data-fi="tipo"><option value="">No tiene</option>
    <option value="pct" ${x?.internos_tipo === 'pct' ? 'selected' : ''}>% del precio de venta</option><option value="monto" ${x?.internos_tipo === 'monto' ? 'selected' : ''}>$ por unidad (o por kilo)</option></select></label>
  <label class="crece" data-fi="valor-l" ${x?.internos_tipo ? '' : 'hidden'}>Cuánto<input class="input" data-fi="valor" inputmode="decimal" autocomplete="off" value="${x?.internos_tipo ? esc(num(x.internos)) : ''}"></label>`;
// Lee los campos de internos: null = no tiene; undefined = mal cargado
function leerInternos(caja) {
  const tipo = $('[data-fi=tipo]', caja).value, valor = numero($('[data-fi=valor]', caja).value);
  if (!tipo) return null;
  return valor > 0 && (tipo !== 'pct' || valor < 100) ? { tipo, valor } : undefined;
}
const seguirTipo = caja => { $('[data-fi=tipo]', caja).onchange = e => { $('[data-fi=valor-l]', caja).hidden = !e.target.value; }; };

// Los impuestos del negocio, o null si no corresponde (sin el módulo, no es el dueño o no es responsable inscripto)
let cargando = null;
async function leer(ctx) {
  if (!(ctx.negocio.modulos || []).includes('factura_electronica') || ctx.yo.rol !== 'admin') return null;
  const r = tomarAlicuotas(await llamar('fe_impuestos'));
  return r.condicion_iva === 'responsable_inscripto' ? r : null;
}
const cargar = ctx => { cargando = leer(ctx).catch(() => null); return cargando; };

// El botón de la barra de Productos: aparece solo si corresponde. Se llama al dibujar la lista.
export function boton(el, ctx, datos) {
  cargar(ctx).then(r => {
    if (!r || !el?.isConnected) return;
    const faltan = datos.productos.filter(p => !r.productos[p.id]?.iva).length;
    el.textContent = `🧾 Impuestos${faltan ? ` (${faltan} sin definir)` : ''}`;
    el.hidden = false;
    el.onclick = () => correr(() => impuestosModal(ctx, datos));
  });
}

// En la ficha del producto. Devuelve { guardar(id) } para llamar después de guardar el producto.
export function enFicha(p, ctx, el) {
  let antes = null;
  (cargando || cargar(ctx)).then(r => {
    if (!r || !el?.isConnected) return;
    const x = p ? r.productos[p.id] : null;
    el.innerHTML = `<div class="fila"><label class="crece">IVA<select class="input" data-fi="iva">${opcionesIva(x?.iva, `Sin definir (usa ${IVA[r.iva_defecto]})`)}</select></label>${camposInternos(x)}</div>`;
    seguirTipo(el);
    antes = { iva: x?.iva || null, tipo: x?.internos_tipo || null, valor: x?.internos_tipo ? +x.internos : null, guardados: r };
  });
  return {
    // Antes de guardar el producto: qué está mal cargado ('' si nada)
    problema: () => antes && leerInternos(el) === undefined ? 'Revisá cuánto son los impuestos internos' : '',
    async guardar(id) {
      if (!antes) return;                    // no corresponde, o no llegó a cargar: no se toca nada
      const iva = $('[data-fi=iva]', el).value || null, int = leerInternos(el);
      if (int === undefined) return;
      const cambia = { ...(iva !== antes.iva ? { iva } : {}), ...((int?.tipo ?? null) !== antes.tipo || (int?.valor ?? null) !== antes.valor ? { internos: int } : {}) };
      if (Object.keys(cambia).length) await llamar('fe_guardar_impuestos', { p: { ids: [id], ...cambia } });
    },
  };
}

// A muchos productos a la vez, con la lista de cómo queda cada uno (se pueden destildar)
async function impuestosModal(ctx, { productos, categorias, visibles }) {
  const [r, provs] = await Promise.all([llamar('fe_impuestos').then(tomarAlicuotas), llamar('proveedores')]);
  const conIva = cod => productos.filter(p => de(p).iva === cod);
  const de = p => r.productos[p.id] || {};
  const catNombre = id => categorias.find(c => c.id === id)?.nombre || '';
  const marcas = [...productos.reduce((mp, p) => { const k = norm(p.marca).trim(); if (k) { const x = mp.get(k) || { nombre: p.marca.trim(), n: 0 }; x.n++; mp.set(k, x); } return mp; }, new Map())].sort((a, b) => a[1].nombre.localeCompare(b[1].nombre, 'es'));
  const sinDefinir = () => productos.filter(p => !de(p).iva);
  const lista = visibles(), excluidos = new Set();
  const m = modal('Impuestos de los productos', `<div class="form ancho">
    <form class="fila" id="fi-defecto"><label class="crece">Para lo sin definir y lo vendido como Varios<select class="input" name="iva">${opcionesIva(r.iva_defecto)}</select></label><button class="btn">Guardar</button></form>
    ${(r.cambios || []).map(k => `<p class="aviso info">Desde el ${dia(k.desde)}, lo que tiene IVA ${esc(IVA[k.de])} pasa solo a ${esc(IVA[k.a])}: no hace falta cambiar los productos. Los precios de venta no cambian.</p>`).join('')}
    <div class="fila"><label class="crece">¿A qué productos?<select class="input" id="fi-ambito">
        <option value="sin">Los que faltan definir (${sinDefinir().length})</option><option value="buscar">Los que coinciden con una búsqueda (ej: cigarrillos)</option>
        <option value="vista">Los que estás viendo en la lista (${lista.length})</option><option value="todos">Todos los productos (${productos.length})</option>
        ${ALICUOTAS.some(a => conIva(a.codigo).length) ? `<optgroup label="Los que tienen un IVA">${ALICUOTAS.filter(a => conIva(a.codigo).length).map(a => `<option value="iva:${esc(a.codigo)}">IVA ${esc(a.nombre)}${a.ofrecer ? '' : ' (no va más)'} (${conIva(a.codigo).length})</option>`).join('')}</optgroup>` : ''}
        <optgroup label="Una categoría">${categorias.map(c => `<option value="cat:${c.id}">${esc(c.nombre)} (${productos.filter(p => p.categoria_id === c.id).length})</option>`).join('')}</optgroup>
        ${provs.length ? `<optgroup label="Un proveedor">${provs.map(p => `<option value="prov:${p.id}">${esc(p.nombre)} (${productos.filter(x => x.proveedor_id === p.id).length})</option>`).join('')}</optgroup>` : ''}
        ${marcas.length ? `<optgroup label="Una marca">${marcas.map(([k, x]) => `<option value="marca:${esc(k)}">Marca ${esc(x.nombre)} (${x.n})</option>`).join('')}</optgroup>` : ''}</select></label>
      <label class="crece" id="fi-q-l" hidden>Que contengan<input class="input" id="fi-q" autocomplete="off"></label></div>
    <div class="fila" id="fi-cambio"><label class="crece">IVA<select class="input" data-fi="iva"><option value="=">No cambiarlo</option>${opcionesIva(null)}<option value="nada">Dejarlo sin definir</option></select></label>
      <label class="crece">¿Cambiar los impuestos internos?<select class="input" id="fi-int"><option value="">No cambiarlos</option><option value="si">Sí</option></select></label></div>
    <div class="fila" id="fi-internos" hidden>${camposInternos(null)}</div>
    <div id="fi-prev"></div>
    <div class="fila fin"><button type="button" class="btn" data-cerrar>Cerrar</button><button type="button" class="btn primario" id="fi-ok" disabled>Aplicar</button></div></div>`,
    { ancho: true, alCerrar: () => ctx.recargar() });
  $('.modal', m.el).classList.add('pm-modal');
  const v = s => $(s, m.el).value;
  const ambito = () => {
    const a = v('#fi-ambito'), t = norm(v('#fi-q')).split(/\s+/).filter(Boolean);
    if (a === 'sin') return sinDefinir();
    if (a === 'buscar') return t.length ? productos.filter(p => { const s = norm(`${p.nombre} ${p.marca || ''} ${cat.codigosDe(p).join(' ')} ${catNombre(p.categoria_id)}`); return t.every(w => s.includes(w)); }) : [];
    if (a === 'vista') return lista;
    if (a.startsWith('iva:')) return conIva(a.slice(4));
    if (a.startsWith('cat:')) return productos.filter(p => p.categoria_id === +a.slice(4));
    if (a.startsWith('prov:')) return productos.filter(p => p.proveedor_id === +a.slice(5));
    if (a.startsWith('marca:')) return productos.filter(p => norm(p.marca).trim() === a.slice(6));
    return productos;
  };
  // { cambio, mal }: lo que se manda a la base
  const cambio = () => {
    const iva = v('#fi-cambio [data-fi=iva]'), conInt = v('#fi-int') === 'si', int = conInt ? leerInternos($('#fi-internos', m.el)) : null;
    return { cambio: { ...(iva !== '=' ? { iva: iva === 'nada' ? null : iva } : {}), ...(conInt && int !== undefined ? { internos: int } : {}) }, mal: conInt && int === undefined };
  };
  const incluidos = l => l.filter(p => !excluidos.has(p.id));
  const contar = () => {
    const l = ambito(), n = incluidos(l).length, c = cambio(), ok = $('#fi-ok', m.el);
    ok.disabled = !n || c.mal || !Object.keys(c.cambio).length;
    ok.textContent = n ? `Aplicar a ${n} producto${n === 1 ? '' : 's'}` : 'Aplicar';
    if ($('#fi-todos', m.el)) $('#fi-todos', m.el).checked = n === l.length;
  };
  const TOPE = 500;                          // los que se dibujan; se aplica a todos
  function pintar() {
    const l = ambito(), { cambio: c } = cambio();
    $('#fi-q-l', m.el).hidden = v('#fi-ambito') !== 'buscar';
    $('#fi-internos', m.el).hidden = v('#fi-int') !== 'si';
    const ivaDe = x => x ? IVA[x] : `<span class="muted">sin definir (${IVA[r.iva_defecto]})</span>`;
    const fila = p => {
      const a = de(p), ivaN = 'iva' in c ? c.iva : a.iva, intN = 'internos' in c ? (c.internos ? { internos_tipo: c.internos.tipo, internos: c.internos.valor } : null) : a;
      return `<tr><td><label class="check"><input type="checkbox" data-id="${p.id}" ${excluidos.has(p.id) ? '' : 'checked'}> ${esc(p.nombre)}</label></td>
        <td>${ivaDe(a.iva)}${ivaN !== (a.iva ?? null) && 'iva' in c ? ` → <b>${ivaDe(ivaN)}</b>` : ''}</td>
        <td>${esc(textoInternos(a)) || '<span class="muted">no tiene</span>'}${'internos' in c && textoInternos(intN) !== textoInternos(a) ? ` → <b>${esc(textoInternos(intN)) || 'no tiene'}</b>` : ''}</td></tr>`;
    };
    $('#fi-prev', m.el).innerHTML = l.length ? `<div class="pm-lista"><table class="tabla"><thead><tr><th><label class="check"><input type="checkbox" id="fi-todos"> Producto</label></th><th>IVA</th><th>Impuestos internos</th></tr></thead>
        <tbody>${l.slice(0, TOPE).map(fila).join('')}</tbody></table></div>${l.length > TOPE ? `<p class="muted chico">Se muestran ${TOPE} de ${l.length}: se aplica a todos los tildados y a los que no se ven.</p>` : ''}`
      : `<p class="muted">${v('#fi-ambito') === 'sin' ? '✅ No falta definir ninguno.' : 'No hay productos.'}</p>`;
    $$('[data-id]', m.el).forEach(i => i.onchange = () => { if (i.checked) excluidos.delete(+i.dataset.id); else excluidos.add(+i.dataset.id); contar(); });
    if ($('#fi-todos', m.el)) $('#fi-todos', m.el).onchange = e => { for (const p of l) if (e.target.checked) excluidos.delete(p.id); else excluidos.add(p.id); pintar(); };
    contar();
  }
  $('#fi-ambito', m.el).onchange = () => { excluidos.clear(); pintar(); if (v('#fi-ambito') === 'buscar') $('#fi-q', m.el).focus(); };
  $('#fi-q', m.el).oninput = () => { excluidos.clear(); pintar(); };
  seguirTipo($('#fi-internos', m.el));
  ['#fi-cambio [data-fi=iva]', '#fi-int', '#fi-internos [data-fi=tipo]'].forEach(s => $(s, m.el).addEventListener('change', pintar));
  $('#fi-internos [data-fi=valor]', m.el).oninput = pintar;
  $('#fi-defecto', m.el).onsubmit = e => {
    e.preventDefault();
    const iva = e.target.iva.value;
    correr(async () => { await llamar('fe_guardar_iva_defecto', { p_iva: iva }); r.iva_defecto = iva; pintar(); aviso('Guardado', 'ok'); });
  };
  $('#fi-ok', m.el).onclick = e => {
    const b = e.currentTarget, ids = incluidos(ambito()).map(p => p.id), { cambio: c } = cambio();
    b.disabled = true;
    correr(async () => {
      try {
        const n = await llamar('fe_guardar_impuestos', { p: { ids, ...c } });
        Object.assign(r, tomarAlicuotas(await llamar('fe_impuestos')));
        $('#fi-ambito option[value=sin]', m.el).textContent = `Los que faltan definir (${sinDefinir().length})`;
        aviso(`Impuestos guardados en ${n} producto${n === 1 ? '' : 's'}`, 'ok');
        excluidos.clear();
      } finally { pintar(); }
    });
  };
  pintar();
}
