// Recuento de stock (Productos → 📋 Recuento de stock, solo el dueño): contar muchos productos, escaneando o escribiendo, y
// ajustar todas las diferencias juntas con un comprobante numerado (AJ-0001), valorizado al costo.
// El recuento abierto vive en la base (recuento_abierto, contar_recuento): cada producto se guarda al contarlo, así se puede
// seguir otro día o desde otra PC. La base guarda el stock que había al contar cada producto y, al confirmar, aplica la
// diferencia sobre el stock de ese momento (lo vendido mientras se contaba queda bien).
import { llamar } from './base.js';
import * as cat from './catalogo.js';
import { $, $$, esc, plata, cant, fecha, numero, aviso, correr, modal, confirmar, cargaSinGuardar, textoPdf } from './ui.js';
import { botonCamara, campoEscaner, seguirLector } from './escaner.js';

// Un AJ es un recuento (Recuento de stock) o un ajuste de un producto (Ajustar stock)
const queEs = r => r.origen === 'ajuste' ? 'Ajuste' : 'Recuento';
const r3 = n => Math.round((+n || 0) * 1000) / 1000;
const sinAcentos = s => String(s ?? '').toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '');
const svg = d => `<svg viewBox="0 0 24 24" aria-hidden="true">${d}</svg>`;
const ICO = {
  lista: svg('<path d="M8 6h12M8 12h12M8 18h12"/><circle cx="4" cy="6" r="1"/><circle cx="4" cy="12" r="1"/><circle cx="4" cy="18" r="1"/>'),
  dif: svg('<path d="M12 4v16M7 20h10M5 8h14"/><path d="m5 8-2.5 6a2.5 2.5 0 0 0 5 0zM19 8l-2.5 6a2.5 2.5 0 0 0 5 0z"/>'),
  falta: svg('<path d="M12 20V7M6 13l6-6 6 6"/><path d="M4 4h16"/>'),
  sobra: svg('<path d="M12 4v13M6 11l6 6 6-6"/><path d="M4 20h16"/>'),
};
// Cada lectura del lector suma 1 (contar pasando cada unidad) o solo ubica el producto para escribir la cantidad. Cada PC lo recuerda.
const leerSuma = () => { try { return localStorage.getItem('recuento-suma') !== 'no'; } catch { return true; } };
const guardarSuma = v => { try { localStorage.setItem('recuento-suma', v ? 'si' : 'no'); } catch { /* sin almacenamiento */ } };
// Una diferencia grande suele ser un error de tipeo (120 en lugar de 12): se marca para revisarla
// En la casilla de la cantidad: 6 o más dígitos seguidos es un código escaneado, no lo contado
const pareceCodigo = v => /^\d{6,}$/.test(v);
const grande = (dif, stock) => Math.abs(dif) >= 10 || (Math.abs(dif) >= 3 && Math.abs(dif) >= Math.abs(+stock) * 0.5);

let pendientes = 0;   // guardados en camino: F5 no recarga mientras haya
cargaSinGuardar(() => pendientes > 0);
let verAnteriores = false;

export async function pantallaRecuento(vista, ctx, alSalir) {
  if (verAnteriores) return anteriores(vista, ctx, alSalir);
  const [cata, abierto] = await Promise.all([llamar('catalogo'), llamar('recuento_abierto')]);
  const prods = new Map(cata.productos.map(p => [p.id, p]));
  const porCodigo = cat.mapaPorCodigo(cata.productos);
  let rec = abierto;   // null hasta que se cuenta el primero
  // los renglones: lo de la base, con el costo y el código del catálogo
  const items = (rec?.items || []).filter(i => i.producto_id).map(i => ({ producto_id: i.producto_id, nombre: i.nombre, codigo: i.codigo,
    por_peso: i.por_peso, contado: String(+i.contado).replace('.', ','), stock: +i.stock_al_contar, costo: +i.costo }));
  let suma = leerSuma();

  vista.innerHTML = `<div class="cabecera"><div><button class="link cf-volver" id="volver">← Productos</button><h2>Recuento de stock</h2></div>
      <div class="acciones"><button class="btn" id="anteriores" title="Los recuentos y los ajustes de un producto confirmados (AJ)">Ajustes anteriores (AJ)</button></div></div>
    <p class="muted">Contá los productos (escaneando o buscándolos) y escribí lo que hay. Cada uno se guarda al contarlo: podés seguir otro día
      o desde otra PC. Al <b>confirmar</b> se ajustan todas las diferencias juntas y queda un comprobante (AJ) valorizado al costo.
      Si se vende mientras contás, no pasa nada: se ajusta la diferencia contra el stock que había cuando contaste cada producto.</p>
    <div class="recuadro-blanco form ancho"><div class="fila">
      <label class="crece">Motivo<input class="input" id="motivo" maxlength="120" value="${esc(rec?.motivo || 'Recuento')}" autocomplete="off"></label>
      <label class="crece">Notas <span class="muted">(opcional: qué sector, quién contó…)</span><input class="input" id="notas" maxlength="300" value="${esc(rec?.notas || '')}" autocomplete="off"></label></div>
      <label class="check"><input type="checkbox" id="suma" ${suma ? 'checked' : ''}> Cada lectura del lector suma 1 <span class="muted">(pasá cada unidad; destildalo para escanear una vez y escribir la cantidad)</span></label></div>
    <div class="buscador escanear">${campoEscaner('Escaneá o escribí el producto que contás')}
      <div id="resultados" class="resultados flotan" hidden></div></div>
    <div class="c-tarjetas" id="tarjetas"></div>
    <div class="fila entre"><div class="c-titulo">${ICO.lista}<h3>Contados <span class="muted" id="cuantos"></span></h3></div><span class="muted chico" id="guardado"></span></div>
    <div class="tabla-caja c-tabla"><table class="tabla" id="lineas"></table></div>
    <div class="fila fin">${rec ? '<button class="btn peligro izq" id="descartar">Descartar el recuento</button>' : ''}
      <button class="btn primario grande" id="confirmar">Confirmar y ajustar el stock</button></div>`;
  $('#volver').onclick = salir;
  $('#anteriores').onclick = async () => { await terminar(); verAnteriores = true; ctx.recargar(); };
  $('#suma').onchange = e => { suma = e.target.checked; guardarSuma(suma); escaner.focus(); };
  async function salir() { await terminar(); alSalir(); }

  // ---- Guardar en la base, en orden, un poco después de cada cambio (contar 12 unidades seguidas es un solo pedido)
  const timers = new Map();
  let cola = Promise.resolve();
  const marcar = () => { $('#guardado').textContent = pendientes ? 'Guardando…' : items.length ? '✓ Guardado' : ''; };
  const programar = (id, espera = 600) => {
    clearTimeout(timers.get(id));
    if (!timers.has(id)) { pendientes++; marcar(); }
    timers.set(id, setTimeout(() => mandar(id), espera));
  };
  function mandar(id) {
    timers.delete(id);
    cola = cola.then(async () => {
      const i = items.find(x => x.producto_id === id);
      const valor = i ? numero(i.contado) : null;
      if (i && !Number.isFinite(valor)) return;   // vacío o mal escrito: todavía no se guarda
      try {
        const r = await llamar('contar_recuento', { p_producto_id: id, p_contado: i ? valor : null });
        if (!rec) { rec = { id: r.recuento_id }; }
        if (i && r.stock_al_contar != null) { i.stock = +r.stock_al_contar; pintar(); }
      } catch (e) { aviso(e.message || 'No se pudo guardar lo contado'); }
    }).finally(() => { pendientes = Math.max(0, pendientes - 1); marcar(); });
  }
  // antes de salir o confirmar: lo que estaba esperando se manda ya
  async function terminar() { for (const id of [...timers.keys()]) { clearTimeout(timers.get(id)); mandar(id); } await cola; }

  // ---- Buscar y agregar
  const escaner = $('#escaner'), res = $('#resultados');
  seguirLector(escaner);
  botonCamara(escaner, { envolver: false, describir: c => porCodigo.get(c.toLowerCase())?.nombre });
  let sugeridos = [], marcado = 0;
  const buscar = t => { const w = sinAcentos(t).split(/\s+/).filter(Boolean);
    return cata.productos.filter(p => { const s = sinAcentos(`${p.nombre} ${p.marca || ''} ${cat.codigosDe(p).join(' ')}`); return w.every(x => s.includes(x)); }).slice(0, 12); };
  function agregar(p, { porLector = false } = {}) {
    escaner.value = ''; res.hidden = true;
    let i = items.find(x => x.producto_id === p.id);
    const sumar = porLector && suma && !p.por_peso;   // lo pesado siempre se escribe
    if (i) {
      items.splice(items.indexOf(i), 1); items.push(i);   // el último contado va arriba
      if (sumar) { i.contado = String(r3((numero(i.contado) || 0) + 1)).replace('.', ','); programar(p.id); }
    } else {
      i = { producto_id: p.id, nombre: p.nombre, codigo: p.codigo, por_peso: p.por_peso, contado: sumar ? '1' : '', stock: +p.stock, costo: +p.costo || 0 };
      items.push(i);
      if (sumar) programar(p.id);
    }
    pintar({ nuevo: p.id });
    if (!sumar) $(`[data-c="${p.id}"]`)?.select(); else escaner.focus();   // para escribir lo contado, el foco va a su casilla
  }
  const pintarSug = () => {
    res.hidden = false;
    res.innerHTML = sugeridos.map((p, k) => `<button class="resultado ${k === marcado ? 'marcado' : ''}" data-s="${k}" tabindex="-1"><span>${esc(p.nombre)}</span><span class="muted">${p.codigo ? esc(p.codigo) : ''}</span>${items.some(i => i.producto_id === p.id) ? '<span class="etiqueta bien">contado</span>' : ''}</button>`).join('')
      || '<p class="muted sin">No hay productos con ese nombre.</p>';
    $$('[data-s]', res).forEach(b => b.onmousedown = e => { e.preventDefault(); agregar(sugeridos[+b.dataset.s]); });
  };
  escaner.oninput = () => {
    const t = escaner.value.trim();
    if (t.length < 2 || /^\d{6,}$/.test(t)) { res.hidden = true; return; }
    sugeridos = buscar(t); marcado = 0; pintarSug();
  };
  escaner.onkeydown = e => {
    if (['ArrowDown', 'ArrowUp'].includes(e.key) && !res.hidden && sugeridos.length) { e.preventDefault(); marcado = (marcado + (e.key === 'ArrowDown' ? 1 : -1) + sugeridos.length) % sugeridos.length; return pintarSug(); }
    if (e.key !== 'Enter') return;
    e.preventDefault();
    const t = escaner.value.trim();
    const porCod = porCodigo.get(t.toLowerCase());
    const p = porCod || (!res.hidden && sugeridos[marcado]);
    if (p) agregar(p, { porLector: !!porCod });
    else if (t) { aviso(`No hay ningún producto con "${t}"`); escaner.select(); }
  };
  escaner.onblur = () => setTimeout(() => { res.hidden = true; }, 150);

  // ---- La tabla y las tarjetas
  const dif = i => { const c = numero(i.contado); return Number.isFinite(c) ? r3(c - i.stock) : null; };
  function pintar({ nuevo } = {}) {
    const unidad = i => i.por_peso ? ' kg' : '';
    $('#lineas').innerHTML = items.length ? `<thead><tr><th>Producto</th><th class="num">En el sistema</th><th class="num">Contado</th><th class="num">Diferencia</th><th class="num">Valor al costo</th><th></th></tr></thead><tbody>
      ${items.slice().reverse().map(i => { const d = dif(i);
        return `<tr class="${i.producto_id === nuevo ? 'p-guardado' : ''}"><td>${esc(i.nombre)}${i.codigo ? `<div class="muted chico">${esc(i.codigo)}</div>` : ''}</td>
          <td class="num">${cant(i.stock)}${unidad(i)}</td>
          <td class="num"><input class="input cant" data-c="${i.producto_id}" value="${esc(i.contado)}" inputmode="decimal" placeholder="¿cuánto hay?" autocomplete="off"></td>
          <td class="num nowrap ${d > 0 ? 'ok' : d < 0 ? 'mal' : ''}">${d == null ? '<span class="muted">—</span>' : d === 0 ? '<span class="muted">bien</span>'
            : `${d > 0 ? '+' : '−'}${cant(Math.abs(d))}${unidad(i)}${grande(d, i.stock) ? ' <span title="Diferencia grande: revisá que esté bien contado">⚠️</span>' : ''}`}</td>
          <td class="num nowrap ${d < 0 ? 'mal' : ''}">${d ? `${d < 0 ? '−' : ''}${plata(Math.abs(d * i.costo))}` : ''}</td>
          <td><button class="link" data-quitar="${i.producto_id}" title="Sacarlo del recuento">✕</button></td></tr>`; }).join('')}</tbody>`
      : '<tbody><tr><td class="muted vacio">Todavía no contaste ningún producto. Escaneá el primero.</td></tr></tbody>';
    $$('[data-c]', $('#lineas')).forEach(inp => {
      const i = items.find(x => x.producto_id === +inp.dataset.c);
      inp.onfocus = () => inp.select();
      inp.onchange = () => {
        if (pareceCodigo(inp.value.trim())) { aviso('Eso parece un código de barras, no una cantidad'); inp.value = i.contado; return; }
        i.contado = inp.value.trim(); if (Number.isFinite(numero(i.contado)) && numero(i.contado) >= 0) programar(i.producto_id, 0); else if (i.contado) aviso('Revisá lo contado'); pintar(); };
      inp.onkeydown = e => {
        if (e.key !== 'Enter') return;
        e.preventDefault();
        // ¿Escanearon el próximo producto con el foco en la cantidad? Un código no es una cantidad: se toma como escaneo
        const v = inp.value.trim();
        if (pareceCodigo(v)) {
          inp.value = i.contado;
          const q = porCodigo.get(v.toLowerCase());
          if (q) return agregar(q, { porLector: true });
          aviso(`"${v}" parece un código de barras, no una cantidad`); return inp.select();
        }
        inp.blur(); escaner.focus();
      };
    });
    $$('[data-quitar]').forEach(b => b.onclick = () => {
      const id = +b.dataset.quitar, k = items.findIndex(x => x.producto_id === id);
      items.splice(k, 1); programar(id, 0); pintar();
    });
    // tarjetas: lo contado, con diferencia y el valor al costo
    const conDif = items.filter(i => dif(i)), valor = i => (dif(i) || 0) * i.costo;
    const falta = -conDif.filter(i => valor(i) < 0).reduce((s, i) => s + valor(i), 0), sobra = conDif.filter(i => valor(i) > 0).reduce((s, i) => s + valor(i), 0);
    const tarjeta = (color, ico, etq, v, sub) => `<div class="c-tarjeta ${color}"><span class="c-ico">${ico}</span><div><div class="etq">${etq}</div><div class="valor">${v}</div><div class="c-sub">${sub}</div></div></div>`;
    $('#tarjetas').innerHTML = tarjeta(items.length ? 'azul' : 'gris', ICO.lista, 'Contados', items.length, `${items.filter(i => dif(i) === 0).length} sin diferencia`)
      + tarjeta(conDif.length ? 'naranja' : 'gris', ICO.dif, 'Con diferencia', conDif.length, conDif.length ? `neto ${sobra - falta < 0 ? '−' : ''}${plata(Math.abs(sobra - falta))} al costo` : 'todo coincide')
      + tarjeta(falta ? 'rojo' : 'gris', ICO.falta, 'Faltante', plata(falta), 'lo que hay de menos, al costo')
      + tarjeta(sobra ? 'verde' : 'gris', ICO.sobra, 'Sobrante', plata(sobra), 'lo que hay de más, al costo');
    $('#cuantos').textContent = items.length ? `(${items.length})` : '';
    marcar();
  }
  pintar();

  // ---- Motivo y notas: se guardan con el recuento
  const datos = () => ({ motivo: $('#motivo').value.trim() || 'Recuento', notas: $('#notas').value.trim() });
  $('#motivo').onchange = $('#notas').onchange = () => { if (rec || items.length) correr(async () => { rec = await llamar('empezar_recuento', { p: datos() }); }); };

  if ($('#descartar')) $('#descartar').onclick = async () => {
    if (!await confirmar('Descartar el recuento', `Se borra lo contado (${items.length} producto${items.length === 1 ? '' : 's'}). El stock no cambia.`, 'Descartar')) return;
    correr(async () => { await terminar(); await llamar('descartar_recuento'); aviso('Recuento descartado', 'ok'); ctx.recargar(); });
  };

  $('#confirmar').onclick = async () => {
    if (!items.length) return aviso('Todavía no contaste ningún producto');
    const vacios = items.filter(i => !Number.isFinite(numero(i.contado)));
    if (vacios.length) { $(`[data-c="${vacios[0].producto_id}"]`)?.focus(); return aviso(`Falta escribir lo contado de ${vacios.map(i => i.nombre).slice(0, 3).join(', ')}${vacios.length > 3 ? '…' : ''}`); }
    const conDif = items.filter(i => dif(i)), grandes = conDif.filter(i => grande(dif(i), i.stock));
    const neto = conDif.reduce((s, i) => s + dif(i) * i.costo, 0);
    const texto = conDif.length
      ? `Se ajusta el stock de ${conDif.length} producto${conDif.length === 1 ? '' : 's'} (neto ${neto < 0 ? '−' : ''}${plata(Math.abs(neto))} al costo). `
        + `${items.length - conDif.length ? `Los ${items.length - conDif.length} sin diferencia quedan en el comprobante. ` : ''}`
        + `${grandes.length ? `\n\n⚠️ Revisá las diferencias grandes: ${grandes.slice(0, 5).map(i => `${i.nombre} (${dif(i) > 0 ? '+' : '−'}${cant(Math.abs(dif(i)))})`).join(', ')}${grandes.length > 5 ? '…' : ''}.` : ''}`
      : `Los ${items.length} productos contados coinciden con el sistema: el stock no cambia, pero queda el comprobante.`;
    if (!await confirmar('Confirmar el recuento', texto, 'Confirmar')) return;
    correr(async () => {
      await terminar();
      if (!rec?.id) rec = await llamar('empezar_recuento', { p: datos() });
      const r = await llamar('confirmar_recuento', { p: { id: rec.id, ...datos() } });
      aviso(`Recuento ${r.etiqueta} confirmado${r.stock_negativo.length ? ` · quedó stock negativo en ${r.stock_negativo.join(', ')}` : ''}`, r.stock_negativo.length ? 'info' : 'ok');
      await cat.actualizar();
      ctx.recargar();
      verRecuento(r.id, ctx, () => ctx.recargar());
    });
  };
  escaner.focus();
}

// ---- Los recuentos confirmados (y anulados)
async function anteriores(vista, ctx, alSalir) {
  const lista = await llamar('recuentos');
  const signo = n => `${+n < 0 ? '−' : ''}${plata(Math.abs(+n))}`;
  vista.innerHTML = `<div class="cabecera"><div><button class="link cf-volver" id="volver">← Recuento de stock</button><h2>Ajustes de stock (AJ)</h2></div></div>
    <div class="tabla-caja c-tabla"><table class="tabla">${lista.length ? `<thead><tr><th>Nº</th><th>Fecha</th><th>Tipo</th><th>Motivo</th><th>Lo hizo</th>
        <th class="num">Contados</th><th class="num">Con diferencia</th><th class="num">Faltante</th><th class="num">Sobrante</th><th class="num">Neto</th></tr></thead><tbody>
      ${lista.map(r => `<tr class="clic ${r.estado === 'anulado' ? 'anulada' : ''}" data-id="${r.id}"><td class="nowrap"><b>${esc(r.etiqueta)}</b>${r.estado === 'anulado' ? ' <span class="etiqueta">anulado</span>' : ''}</td>
        <td class="nowrap">${fecha(r.fecha)}</td>
        <td>${r.origen === 'ajuste' ? `Ajuste<div class="muted chico">${esc(r.producto || '')}</div>` : `Recuento<div class="muted chico">${r.contados} producto${+r.contados === 1 ? '' : 's'}</div>`}</td>
        <td>${esc(r.motivo)}${r.notas ? `<div class="muted chico">${esc(r.notas)}</div>` : ''}</td><td>${esc(r.usuario || '')}</td>
        <td class="num">${r.contados}</td><td class="num">${r.con_diferencia}</td><td class="num mal">${+r.faltante ? plata(r.faltante) : ''}</td>
        <td class="num ok">${+r.sobrante ? plata(r.sobrante) : ''}</td><td class="num"><b>${signo(r.neto)}</b></td></tr>`).join('')}</tbody>`
      : '<tbody><tr><td class="muted vacio">Todavía no hay recuentos ni ajustes con comprobante.</td></tr></tbody>'}</table></div>`;
  $('#volver').onclick = () => { verAnteriores = false; ctx.recargar(); };
  $$('tr[data-id]', vista).forEach(tr => tr.onclick = () => verRecuento(+tr.dataset.id, ctx, () => ctx.recargar()));
}

// El comprobante: lo abren la lista, la confirmación y la ficha de stock (alCambiar: al anularlo)
export function verRecuento(id, ctx, alCambiar = () => {}) {
  correr(async () => {
    const r = await llamar('recuento', { p_id: id });
    const signo = n => `${+n < 0 ? '−' : +n > 0 ? '+' : ''}`;
    const m = modal(`${queEs(r)} ${r.etiqueta || ''}`, `<dl class="kv">
        <dt>Fecha</dt><dd>${fecha(r.fecha)} · ${esc(r.confirmado_por || '')}</dd><dt>Motivo</dt><dd>${esc(r.motivo)}</dd>
        ${r.notas ? `<dt>Notas</dt><dd>${esc(r.notas)}</dd>` : ''}
        <dt>Resultado</dt><dd>${r.contados} contado${+r.contados === 1 ? '' : 's'} · ${r.con_diferencia} con diferencia · faltante <b class="mal">${plata(r.faltante)}</b> · sobrante <b class="ok">${plata(r.sobrante)}</b></dd>
        ${r.estado === 'anulado' ? `<dt>Anulado</dt><dd class="mal">${fecha(r.anulado_fecha)} · ${esc(r.anulado_por)}</dd>` : ''}</dl>
      <div class="tabla-caja"><table class="tabla"><thead><tr><th>Producto</th><th class="num">En el sistema</th><th class="num">Contado</th><th class="num">Diferencia</th><th class="num">Costo</th><th class="num">Valor</th></tr></thead><tbody>
        ${r.items.map(i => `<tr><td>${esc(i.nombre)}</td><td class="num">${cant(i.stock_al_contar)}</td><td class="num">${cant(i.contado)}</td>
          <td class="num ${+i.diferencia < 0 ? 'mal' : +i.diferencia > 0 ? 'ok' : 'muted'}">${+i.diferencia ? signo(i.diferencia) + cant(Math.abs(i.diferencia)) : 'bien'}</td>
          <td class="num">${plata(i.costo)}</td><td class="num">${+i.valor ? signo(i.valor) + plata(Math.abs(i.valor)) : ''}</td></tr>`).join('')}</tbody>
        <tfoot><tr><th colspan="5">Neto al costo</th><th class="num">${signo(r.neto)}${plata(Math.abs(r.neto))}</th></tr></tfoot></table></div>
      <p class="muted chico">"En el sistema" es el stock cuando se contó cada producto; la diferencia se aplicó sobre el stock al confirmar.</p>
      <div class="fila fin">${r.estado === 'confirmado' ? `<button class="btn peligro izq" id="anular">Anular ${queEs(r).toLowerCase()}</button>` : ''}
        <button class="btn" id="pdf">📄 PDF</button><button class="btn primario" data-cerrar>Cerrar</button></div>`, { ancho: true });
    $('#pdf', m.el).onclick = () => correr(() => pdfRecuento(r, ctx));
    if ($('#anular', m.el)) $('#anular', m.el).onclick = async () => {
      if (!await confirmar(`Anular ${queEs(r).toLowerCase()}`, `Se revierten las diferencias del ${r.etiqueta}: cada producto vuelve a tener lo que tenía antes de este ajuste (más lo que se movió después).`, 'Anular')) return;
      correr(async () => {
        await llamar('anular_recuento', { p_id: r.id });
        m.cerrar(); aviso(`${queEs(r)} ${r.etiqueta} anulado`, 'ok');
        await cat.actualizar(); alCambiar();
      });
    };
  });
}

async function pdfRecuento(r, ctx) {
  const [{ jsPDF }, { autoTable }] = await Promise.all([import('https://cdn.jsdelivr.net/npm/jspdf@4.2.1/+esm'),
    import('https://cdn.jsdelivr.net/npm/jspdf-autotable@5.0.9/+esm')]);
  const n = { nombre: ctx.negocio.nombre, ...(ctx.config?.negocio || {}) };
  const doc = new jsPDF({ unit: 'mm', format: 'a4' });
  const signo = x => `${+x < 0 ? '-' : +x > 0 ? '+' : ''}`;   // en el PDF, el guion común (la letra del PDF no trae el signo menos)
  let d = 0;   // lo que se alargaron los renglones de arriba (unas notas largas pasan al renglón de abajo)
  doc.setFontSize(11); d += textoPdf(doc, [n.nombre, n.cuit && 'CUIT ' + n.cuit, n.direccion].filter(Boolean).join(' · '), 14, 16);
  doc.setFontSize(18); d += textoPdf(doc, `${r.origen === 'ajuste' ? 'Ajuste' : 'Recuento'} de stock ${r.etiqueta}${r.estado === 'anulado' ? ' (ANULADO)' : ''}`, 14, 27 + d);
  doc.setFontSize(10);
  d += textoPdf(doc, `${fecha(r.fecha)} · ${r.confirmado_por || ''} · Motivo: ${r.motivo}${r.notas ? ' · ' + r.notas : ''}`, 14, 34 + d);
  d += textoPdf(doc, `${r.contados} productos contados, ${r.con_diferencia} con diferencia. Faltante ${plata(r.faltante)} · sobrante ${plata(r.sobrante)} · neto ${signo(r.neto)}${plata(Math.abs(r.neto))} (al costo)`, 14, 34 + d + doc.getLineHeight() / doc.internal.scaleFactor);
  autoTable(doc, {
    startY: 44 + d, head: [['Producto', 'En el sistema', 'Contado', 'Diferencia', 'Costo', 'Valor']],
    body: r.items.map(i => [i.nombre, cant(i.stock_al_contar), cant(i.contado), +i.diferencia ? signo(i.diferencia) + cant(Math.abs(i.diferencia)) : 'bien',
      plata(i.costo), +i.valor ? signo(i.valor) + plata(Math.abs(i.valor)) : '']),
    foot: [[{ content: 'Neto al costo', colSpan: 5 }, `${signo(r.neto)}${plata(Math.abs(r.neto))}`]],
    styles: { fontSize: 9 }, headStyles: { fillColor: [46, 125, 82] }, footStyles: { fillColor: [235, 240, 236], textColor: 20 },
    columnStyles: { 1: { halign: 'right' }, 2: { halign: 'right' }, 3: { halign: 'right' }, 4: { halign: 'right' }, 5: { halign: 'right' } },
  });
  doc.save(`recuento-${r.etiqueta}.pdf`);
}
