// Recibir mercadería (depósito): quien recibe cuenta lo que llegó, en unidades o bultos, y marca lo roto. Al confirmar entra el
// stock y queda una compra con factura pendiente (recibir_mercaderia). La usa el dueño y, si lo permite, el empleado: acá no
// se muestran costos, y la base tampoco se los manda. Lo cargado se guarda en este aparato hasta confirmar.
import { llamar } from './base.js';
import * as cat from './catalogo.js';
import { $, $$, esc, cant, fecha, numero, aviso, correr, modal, confirmar, tarjeta, enBultos, cantidadConBultos, textoBotonBulto, sumarBulto } from './ui.js';
import { botonCamara, campoEscaner, seguirLector } from './escaner.js';
import { productoNoEncontrado } from './alta-producto.js';
import { avisarListas } from './entregas.js';
import { verCompra } from './compras.js';

// El dueño siempre; el empleado, si está permitido en Ajustes (en un mayorista viene permitido). La base lo controla (puede_recibir).
export const empleadoRecibe = (config, negocio) => config?.recibe_empleado ?? negocio?.rubro === 'mayorista';
export const puedeRecibir = (yo, config, negocio) => yo?.rol === 'admin' || empleadoRecibe(config, negocio);

const r3 = n => Math.round((+n || 0) * 1000) / 1000;
const escrito = n => String(n).replace('.', ',');   // como se escribe en una casilla
const pareceCodigo = t => /^\d{6,}$/.test(t);
const sinAcentos = s => String(s ?? '').toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '');
const cuantos = (n, uno, varios) => `${n} ${n === 1 ? uno : varios}`;
const texto = (n, id) => { const b = enBultos(n, cat.producto(id)?.bulto); return b ? `${cant(n)} (${b})` : cant(n); };

// ---------- Lo que se está cargando (en este aparato, por negocio y usuario) ----------
const clave = ctx => `kioscos.recepcion.${ctx.negocio.id}.${ctx.yo.id}`;
const leer = ctx => { try { return JSON.parse(localStorage.getItem(clave(ctx))); } catch { return null; } };
const guardar = (ctx, d) => { try { if (d) localStorage.setItem(clave(ctx), JSON.stringify(d)); else localStorage.removeItem(clave(ctx)); } catch { /* sin almacenamiento */ } };
const conAlgo = d => !!d && (d.items.length > 0 || d.no_cargados.length > 0);
let cargando = false;

export async function pantallaRecepcion(vista, ctx) {
  const datos = await llamar('recepciones');
  if (cargando) return formRecepcion(vista, ctx, datos.proveedores, datos.pedidos || []);
  const d = leer(ctx), lista = datos.recepciones;
  vista.innerHTML = `<div class="cabecera"><h2>Recibir mercadería</h2><div class="acciones">
      <button class="btn primario" id="empezar">📥 ${conAlgo(d) ? 'Seguir con la que empezaste' : 'Recibir mercadería'}</button></div></div>
    <p class="muted">Contá lo que llegó y marcá lo que vino roto. Al confirmar entra al stock.</p>
    <h3>Últimos 30 días</h3>
    ${lista.length ? `<div class="rp-lista">${lista.map(r => `<div class="rp-tarjeta" data-id="${r.id}">
        <div class="rp-cab"><span class="rp-nombre">${esc(r.proveedor)}</span>${etiquetas(r)}</div>
        <div class="muted chico">${fecha(r.fecha)} · ${esc(r.usuario)}${r.remito ? ` · remito ${esc(r.remito)}` : ''}${r.pedido ? ` · pedido N.º ${r.pedido}` : ''}</div>
        <div class="chico">${cuantos(r.items.length, 'producto', 'productos')}</div></div>`).join('')}</div>`
      : '<p class="muted">Todavía no se recibió nada.</p>'}`;
  $('#empezar').onclick = () => { cargando = true; ctx.recargar(); };
  $$('.rp-tarjeta[data-id]', vista).forEach(t => tarjeta(t, () => {
    const r = lista.find(x => x.id === +t.dataset.id);
    if (ctx.yo.rol === 'admin') verCompra(r.id, ctx); else verRecepcion(r);
  }));
}

const etiquetas = r => r.anulada ? '<span class="etiqueta">anulada</span>'
  : `<span>${r.rotos.length ? '<span class="etiqueta alerta">con rotos</span> ' : ''}${r.no_cargados.length ? '<span class="etiqueta pendiente">falta cargar</span> ' : ''}${r.corregida ? '<span class="etiqueta info">corregida</span>' : ''}</span>`;

// Lo roto y lo que no estaba en el catálogo (también en el detalle de la compra)
export const htmlDiferencias = ({ rotos = [], no_cargados = [] }) => `
  ${rotos.length ? `<div class="p-aviso"><b>Vino roto</b> (no entró al stock): ${rotos.map(x => `${cant(x.cantidad)} ${esc(x.nombre)}`).join(', ')}</div>` : ''}
  ${no_cargados.length ? `<div class="p-aviso"><b>Llegó y no está cargado en Productos</b> (no entró al stock): ${no_cargados.map(x => `${cant(x.cantidad)} ${esc(x.nombre)}${x.codigo ? ` <span class="mono">${esc(x.codigo)}</span>` : ''}`).join(', ')}</div>` : ''}`;

function verRecepcion(r) {
  modal(`Recepción de ${r.proveedor}`, `<p class="muted">${fecha(r.fecha)} · ${esc(r.usuario)}${r.remito ? ` · remito ${esc(r.remito)}` : ''}${r.pedido ? ` · pedido N.º ${r.pedido}` : ''}</p>
    ${r.anulada ? '<p class="mal">Anulada</p>' : ''}
    ${r.items.length ? `<div class="tabla-caja"><table class="tabla"><thead><tr><th>Producto</th><th class="num">Entró</th></tr></thead><tbody>
      ${r.items.map(i => `<tr><td>${esc(i.nombre)}</td><td class="num">${texto(i.cantidad, i.producto_id)}</td></tr>`).join('')}</tbody></table></div>` : ''}
    ${htmlDiferencias(r)}${r.corregida ? '<p class="muted chico">El dueño corrigió las cantidades.</p>' : ''}
    ${r.notas ? `<p class="muted">${esc(r.notas)}</p>` : ''}
    <div class="fila fin"><button class="btn primario" data-cerrar>Cerrar</button></div>`);
}

// ---------- Contar lo que llega ----------
async function formRecepcion(vista, ctx, proveedores, pedidos) {
  await cat.actualizar().catch(() => {});
  const d = leer(ctx) || { clave: crypto.randomUUID(), proveedor_id: '', pedido_id: '', proveedor: '', remito: '', notas: '', items: [], no_cargados: [] };
  d.items = d.items.filter(i => cat.producto(i.producto_id));
  if (d.proveedor_id && !proveedores.some(p => p.id === +d.proveedor_id)) d.proveedor_id = '';
  const salvar = () => guardar(ctx, d);
  // Los pedidos que se esperan de ese proveedor: se elige cuál es (o ninguno). Las cantidades recién se ven al terminar de contar.
  const pedidosDe = () => pedidos.filter(p => p.proveedor_id === +d.proveedor_id);
  if (!pedidosDe().length || (d.pedido_id !== 'no' && !pedidosDe().some(p => p.id === +d.pedido_id))) d.pedido_id = '';
  const pintarPedidos = () => {
    const l = pedidosDe();
    $('#pedido-box').hidden = !l.length;
    $('#pedido').innerHTML = `<option value="">Elegí…</option>${l.map(p => `<option value="${p.id}">Pedido N.º ${p.numero} · ${fecha(p.fecha)}</option>`).join('')}<option value="no">Ninguno: vino sin pedido</option>`;
    $('#pedido').value = d.pedido_id;
  };
  vista.innerHTML = `<div class="cabecera"><h2>Recibir mercadería</h2><div class="acciones"><button class="btn" id="descartar">Descartar</button><button class="btn" id="volver">Volver</button></div></div>
    <div class="recuadro-blanco form ancho"><div class="fila">
      <label class="crece">Proveedor<select class="input" id="prov"><option value="">Elegí el proveedor…</option>
        ${proveedores.map(p => `<option value="${p.id}" ${+d.proveedor_id === p.id ? 'selected' : ''}>${esc(p.nombre)}</option>`).join('')}
        <option value="otro" ${d.proveedor_id === 'otro' ? 'selected' : ''}>No está en la lista…</option></select></label>
      <label class="crece" id="otro-box" ${d.proveedor_id === 'otro' ? '' : 'hidden'}>¿Quién lo trajo?<input class="input" id="otro" maxlength="80" value="${esc(d.proveedor)}" autocomplete="off"></label>
      <label class="crece" id="pedido-box" hidden>¿De qué pedido es?<select class="input" id="pedido"></select></label>
      <label class="crece">N.º de remito <span class="muted">(si trae)</span><input class="input" id="remito" maxlength="60" value="${esc(d.remito)}" autocomplete="off"></label></div></div>
    <div class="buscador escanear">${campoEscaner('Escaneá o escribí lo que llegó')}<div id="resultados" class="resultados flotan" hidden></div></div>
    <p class="muted chico">Cada lectura suma 1. Para los bultos cerrados, usá el botón del renglón o escribí 2b.</p>
    <div class="rec-lista" id="lineas"></div>
    <div class="recuadro-blanco form ancho">
      <label>Notas <span class="muted">(opcional: si faltó algo del remito, si vino otra cosa…)</span><input class="input" id="notas" maxlength="300" value="${esc(d.notas)}" autocomplete="off"></label>
      <div class="fila fin"><button class="btn primario grande" id="confirmar">Revisar y confirmar</button></div></div>`;
  $('#prov').onchange = e => { d.proveedor_id = e.target.value; d.pedido_id = ''; pintarPedidos(); $('#otro-box').hidden = d.proveedor_id !== 'otro'; if (d.proveedor_id === 'otro') $('#otro').focus(); salvar(); };
  pintarPedidos();
  $('#pedido').onchange = e => { d.pedido_id = e.target.value; salvar(); };
  for (const [id, campo] of [['otro', 'proveedor'], ['remito', 'remito'], ['notas', 'notas']]) $('#' + id).oninput = e => { d[campo] = e.target.value; salvar(); };

  // ---- Escanear o buscar
  const escaner = $('#escaner'), res = $('#resultados');
  seguirLector(escaner);
  botonCamara(escaner, { envolver: false, describir: c => cat.porCodigoDeBarras(c)?.nombre });
  let sugeridos = [], marcado = 0;
  const agregar = (p, porLector) => {
    escaner.value = ''; res.hidden = true;
    let i = d.items.find(x => x.producto_id === p.id);
    if (i) d.items.splice(d.items.indexOf(i), 1); else i = { producto_id: p.id, cantidad: '', rotos: '' };
    d.items.push(i);   // lo último, arriba
    if (porLector && !p.por_peso) i.cantidad = escrito(r3((numero(i.cantidad) || 0) + 1));
    pintar();
    if (porLector && !p.por_peso) escaner.focus(); else $(`[data-c="${p.id}"]`)?.select();
  };
  const noEsta = t => {
    if (ctx.yo.rol === 'admin') return productoNoEncontrado(t, { productos: cat.productos(), categorias: cat.categorias(), config: ctx.config,
      alElegir: async p => { await cat.actualizar().catch(() => {}); if (cat.producto(p.id)) agregar(cat.producto(p.id), pareceCodigo(t)); } });
    noCargado(t, p => agregar(p, pareceCodigo(t)), x => { d.no_cargados.push(x); pintar(); });
  };
  const procesar = t => {
    const p = cat.porCodigoDeBarras(t);
    if (p) agregar(p, true); else if (!res.hidden && sugeridos[marcado]) agregar(sugeridos[marcado], false); else { escaner.value = ''; res.hidden = true; noEsta(t); }
  };
  const pintarSug = () => {
    res.hidden = false;
    res.innerHTML = sugeridos.map((p, k) => `<button class="resultado ${k === marcado ? 'marcado' : ''}" data-s="${k}" tabindex="-1"><span>${esc(p.nombre)}</span><span class="muted">${esc(p.codigo || '')}</span></button>`).join('')
      || '<p class="muted sin">No hay productos con ese nombre: apretá Enter para anotarlo.</p>';
    $$('[data-s]', res).forEach(b => b.onmousedown = e => { e.preventDefault(); agregar(sugeridos[+b.dataset.s], false); });
  };
  escaner.oninput = () => {
    const t = escaner.value.trim();
    if (t.length < 2 || pareceCodigo(t)) { sugeridos = []; res.hidden = true; return; }
    sugeridos = cat.buscar(t, 12); marcado = 0; pintarSug();
  };
  escaner.onkeydown = e => {
    if (['ArrowDown', 'ArrowUp'].includes(e.key) && !res.hidden && sugeridos.length) { e.preventDefault(); marcado = (marcado + (e.key === 'ArrowDown' ? 1 : -1) + sugeridos.length) % sugeridos.length; return pintarSug(); }
    if (e.key !== 'Enter') return;
    e.preventDefault();
    if (escaner.value.trim()) procesar(escaner.value.trim());
  };
  escaner.onblur = () => setTimeout(() => { res.hidden = true; }, 150);

  // ---- Los renglones
  function pintar() {
    salvar();
    $('#lineas').innerHTML = [
      ...d.items.slice().reverse().map(i => { const p = cat.producto(i.producto_id), id = p.id, b = enBultos(numero(i.cantidad), p.bulto);
        return `<div class="rec-item"><div class="rec-nombre"><b>${esc(p.nombre)}</b>${p.codigo ? `<div class="muted chico">${esc(p.codigo)}</div>` : ''}</div>
          <button class="btn chico peligro" data-quitar="${id}" title="Sacar" aria-label="Sacar ${esc(p.nombre)}">✕</button>
          <label class="chico">Llegó bien${p.por_peso ? ' (kg)' : ''}<input class="input" data-c="${id}" value="${esc(i.cantidad)}" inputmode="${+p.bulto >= 2 ? 'text' : 'decimal'}" autocomplete="off"></label>
          <label class="chico">Roto<input class="input" data-r="${id}" value="${esc(i.rotos)}" inputmode="decimal" placeholder="0" autocomplete="off"></label>
          ${+p.bulto >= 2 ? `<div class="rec-bulto"><button class="btn chico" data-b="${id}">${textoBotonBulto(numero(i.cantidad) || 0, p.bulto)}</button>${b ? ` <span class="muted chico">${b}</span>` : ''}</div>` : ''}</div>`; }),
      ...d.no_cargados.map((x, k) => `<div class="rec-item"><div class="rec-nombre"><b>${esc(x.nombre)}</b> <span class="etiqueta pendiente">no está cargado</span>
          <div class="muted chico">${x.codigo ? esc(x.codigo) + ' · ' : ''}${cant(x.cantidad)} · lo carga el dueño</div></div><button class="btn chico peligro" data-quitar-nc="${k}" aria-label="Sacar ${esc(x.nombre)}">✕</button></div>`),
    ].join('') || '<p class="muted vacio">Escaneá el primer producto.</p>';
    const de = id => d.items.find(x => x.producto_id === +id);
    $$('[data-c], [data-r]', vista).forEach(inp => {
      const id = inp.dataset.c || inp.dataset.r, i = de(id), campo = inp.dataset.c ? 'cantidad' : 'rotos';
      inp.onfocus = () => inp.select();
      inp.oninput = () => { if (!pareceCodigo(inp.value.trim())) { i[campo] = inp.value.trim(); salvar(); } };
      inp.onchange = () => {
        const v = inp.value.trim();
        if (pareceCodigo(v)) { aviso('Eso parece un código de barras, no una cantidad'); return pintar(); }
        const n = cantidadConBultos(v, cat.producto(+id).bulto);
        if (v && !(n >= 0)) aviso('Revisá la cantidad'); else i[campo] = v ? escrito(n) : '';
        pintar();
      };
      inp.onkeydown = e => {
        if (e.key !== 'Enter') return;
        e.preventDefault();
        const v = inp.value.trim();   // escanearon el próximo con el foco en la cantidad
        inp.onchange = null;
        if (pareceCodigo(v)) { pintar(); return procesar(v); }
        const n = cantidadConBultos(v, cat.producto(+id).bulto);
        if (v && !(n >= 0)) aviso('Revisá la cantidad'); else i[campo] = v ? escrito(n) : '';
        pintar(); escaner.focus();
      };
    });
    $$('[data-b]', vista).forEach(b => b.onclick = () => { const i = de(b.dataset.b); i.cantidad = String(sumarBulto(numero(i.cantidad) || 0, cat.producto(i.producto_id).bulto)); pintar(); });
    $$('[data-quitar]', vista).forEach(b => b.onclick = () => { d.items = d.items.filter(x => x.producto_id !== +b.dataset.quitar); pintar(); });
    $$('[data-quitar-nc]', vista).forEach(b => b.onclick = () => { d.no_cargados.splice(+b.dataset.quitarNc, 1); pintar(); });
  }
  pintar();

  const cerrar = () => { cargando = false; ctx.recargar(); };
  $('#volver').onclick = () => { if (!conAlgo(d)) guardar(ctx, null); cerrar(); };
  $('#descartar').onclick = async () => {
    if (conAlgo(d) && !await confirmar('Descartar', '¿Descartar lo que contaste? No entra nada al stock.', 'Descartar')) return;
    guardar(ctx, null); cerrar();
  };
  const sinSenal = e => { throw e.codigo === 'red' ? new Error('Sin señal: lo que contaste quedó guardado en este aparato. Confirmalo cuando vuelva internet.') : e; };
  $('#confirmar').onclick = () => {
    if (!d.proveedor_id) { $('#prov').focus(); return aviso('Elegí el proveedor'); }
    if (d.proveedor_id === 'otro' && !d.proveedor.trim()) { $('#otro').focus(); return aviso('Escribí quién lo trajo'); }
    if (pedidosDe().length && !d.pedido_id) { $('#pedido').focus(); return aviso('Elegí de qué pedido es, o que vino sin pedido'); }
    if (!conAlgo(d)) return aviso('Todavía no contaste nada');
    const items = d.items.map(i => ({ producto_id: i.producto_id, cantidad: i.cantidad ? numero(i.cantidad) : 0, rotos: i.rotos ? numero(i.rotos) : 0 }));
    const mal = items.find(i => !(i.cantidad >= 0) || !(i.rotos >= 0) || i.cantidad + i.rotos === 0);
    if (mal) { $(`[data-c="${mal.producto_id}"]`)?.focus(); return aviso(`Falta contar "${cat.producto(mal.producto_id).nombre}"`); }
    const bien = items.filter(i => i.cantidad > 0), rotos = items.filter(i => i.rotos > 0), pedidoId = +d.pedido_id || null;
    correr(async () => {
    const ped = pedidoId ? await llamar('comparar_pedido', { p_id: pedidoId }).catch(sinSenal) : null;
    const m = modal('¿Está todo?', `<p><b>${esc(d.proveedor_id === 'otro' ? d.proveedor : proveedores.find(p => p.id === +d.proveedor_id).nombre)}</b>${d.remito.trim() ? ` · remito ${esc(d.remito)}` : ' · sin número de remito'}</p>
      ${ped ? htmlComparacion(ped, bien) : bien.length ? `<div class="tabla-caja"><table class="tabla"><thead><tr><th>Entra al stock</th><th class="num">Cantidad</th></tr></thead><tbody>
        ${bien.map(i => `<tr><td>${esc(cat.producto(i.producto_id).nombre)}</td><td class="num">${texto(i.cantidad, i.producto_id)}</td></tr>`).join('')}</tbody></table></div>` : ''}
      ${htmlDiferencias({ rotos: rotos.map(i => ({ nombre: cat.producto(i.producto_id).nombre, cantidad: i.rotos })), no_cargados: d.no_cargados })}
      <div class="fila fin"><button class="btn" data-cerrar>Seguir contando</button><button class="btn primario" id="ok">Confirmar</button></div>`);
    const mandar = forzar => correr(async () => {
      const r = await llamar('recibir_mercaderia', { p: { clave: d.clave, proveedor_id: d.proveedor_id === 'otro' ? null : +d.proveedor_id, pedido_id: pedidoId, proveedor: d.proveedor_id === 'otro' ? d.proveedor : null,
        remito: d.remito, notas: d.notas, items, no_cargados: d.no_cargados, forzar } }).catch(sinSenal);
      if (r.repetido) {
        if (await confirmar('Ese remito ya se recibió', `El remito ${d.remito} lo recibió ${r.repetido.usuario} el ${fecha(r.repetido.fecha)}. ¿Es otra entrega y la recibís igual?`, 'Recibir igual')) return mandar(true);
        return;
      }
      m.cerrar(); guardar(ctx, null); aviso('Listo: la mercadería entró al stock', 'ok');
      await cat.actualizar().catch(() => {});
      cerrar();
      avisarListas(bien.map(i => i.producto_id)).catch(() => {});
    });
    $('#ok', m.el).onclick = () => mandar(false);
    });
  };
}

// Lo que se esperaba de ese pedido contra lo que se contó
function htmlComparacion(ped, bien) {
  const llego = new Map(bien.map(i => [i.producto_id, i.cantidad]));
  const filas = [...ped.items.map(i => ({ ...i, llego: llego.get(i.producto_id) || 0 })),
    ...bien.filter(b => !ped.items.some(i => i.producto_id === b.producto_id)).map(b => ({ producto_id: b.producto_id, nombre: cat.producto(b.producto_id).nombre, falta: 0, llego: b.cantidad }))];
  const dif = f => { const n = r3(f.llego - f.falta); return +f.falta === 0 ? '<span class="etiqueta pendiente">no se esperaba</span>' : n < 0 ? `<span class="etiqueta alerta">faltan ${cant(-n)}</span>` : n > 0 ? `<span class="etiqueta pendiente">${cant(n)} de más</span>` : '<span class="etiqueta bien">bien</span>'; };
  const faltan = filas.some(f => r3(f.llego - f.falta) < 0);
  return `<p class="chico">Contra el <b>pedido N.º ${ped.numero}</b>:</p><div class="tabla-caja"><table class="tabla"><thead><tr><th>Producto</th><th class="num">Se esperaba</th><th class="num">Llegó bien</th><th></th></tr></thead><tbody>
    ${filas.map(f => `<tr><td>${esc(f.nombre)}</td><td class="num">${+f.falta ? cant(f.falta) : '—'}</td><td class="num">${texto(f.llego, f.producto_id)}</td><td>${dif(f)}</td></tr>`).join('')}</tbody></table></div>
    ${faltan ? '<p class="muted chico">Si algo no coincide, volvé a contarlo. Lo que falta queda esperándose en el pedido.</p>' : ''}`;
}

// El empleado encuentra algo que no está: es uno que ya está con otro código, o se anota para que lo cargue el dueño
function noCargado(t, alElegir, alAnotar) {
  const esCodigo = pareceCodigo(t);
  const m = modal('No está cargado', `<p>${esCodigo ? `No hay ningún producto con el código <b>${esc(t)}</b>.` : `No hay ningún producto que se llame "<b>${esc(t)}</b>".`}</p>
    ${esCodigo ? `<div class="alta-otro-codigo"><p class="chico"><b>¿Ya está con otro código?</b> (por ejemplo, cambió el envase) Buscalo y se le agrega este.</p>
      <div class="buscador"><input class="input" id="nc-buscar" placeholder="Buscá el producto por nombre…" autocomplete="off"><div class="resultados" id="nc-res" hidden></div></div></div>` : ''}
    <form class="form" id="f-nc"><p class="chico"><b>Si es nuevo,</b> anotalo: el dueño lo carga después y ahí entra al stock.</p>
      <div class="fila"><label class="crece">Qué es<input class="input" name="nombre" maxlength="120" required value="${esCodigo ? '' : esc(t)}" autocomplete="off"></label>
        <label>Cantidad<input class="input corto" name="cantidad" inputmode="decimal" required autocomplete="off"></label></div>
      <div class="fila fin"><button type="button" class="btn" data-cerrar>Cancelar</button><button class="btn primario">Anotarlo</button></div></form>`);
  if (esCodigo) {
    const inp = $('#nc-buscar', m.el), res = $('#nc-res', m.el);
    inp.focus();
    inp.oninput = () => {
      const lista = inp.value.trim() ? cat.buscar(inp.value, 8) : [];
      res.hidden = !inp.value.trim();
      res.innerHTML = lista.map((p, k) => `<button type="button" class="resultado" data-k="${k}"><span>${esc(p.nombre)}</span><span class="muted mono">${esc(p.codigo || '')}</span></button>`).join('') || '<p class="muted sin">No hay productos con ese nombre.</p>';
      $$('[data-k]', res).forEach(b => b.onclick = () => correr(async () => {
        const p = lista[+b.dataset.k];
        if (!await confirmar('Agregar código', `¿Agregar el código ${t} a "${p.nombre}"? Desde ahora los dos códigos encuentran ese producto.`, 'Agregar')) return;
        await llamar('agregar_codigo_caja', { p_producto_id: p.id, p_codigo: t });
        await cat.actualizar().catch(() => {});
        m.cerrar(); alElegir(cat.producto(p.id) || p);
      }));
    };
  }
  $('#f-nc', m.el).onsubmit = e => {
    e.preventDefault();
    const f = new FormData(e.target), n = numero(f.get('cantidad'));
    if (!f.get('nombre').trim()) return aviso('Escribí qué es');
    if (!(n > 0)) return aviso('Revisá la cantidad');
    m.cerrar(); alAnotar({ codigo: esCodigo ? t : '', nombre: f.get('nombre').trim(), cantidad: n });
  };
}

// ---------- El dueño corrige lo contado (desde el detalle de la compra, mientras falte la factura) ----------
export function corregirRecepcion(c, ctx) {
  correr(async () => {
    const [cata, provs] = await Promise.all([llamar('catalogo'), c.proveedor_id ? [] : llamar('proveedores')]);
    const filas = c.items.map(i => ({ producto_id: i.producto_id, nombre: i.nombre, cantidad: escrito(+i.cantidad) }));
    const faltan = c.recepcion.no_cargados || [];
    const bulto = id => cata.productos.find(p => p.id === id)?.bulto;
    const m = modal('Corregir lo recibido', `<form class="form ancho" id="f-cr">
      <p class="muted">Poné lo que de verdad entró: el stock y la cuenta del proveedor se ajustan por la diferencia. Con 0, el producto sale de la recepción.</p>
      ${c.proveedor_id ? '' : `<label>Proveedor <span class="muted">(lo trajo: ${esc(c.recepcion.proveedor || '—')})</span><select class="input" name="proveedor"><option value="">Sin asignar</option>
        ${provs.map(p => `<option value="${p.id}">${esc(p.nombre)}</option>`).join('')}</select></label>`}
      ${htmlDiferencias({ no_cargados: faltan })}
      <div class="tabla-caja"><table class="tabla" id="cr-filas"></table></div>
      <div class="buscador"><input class="input" id="cr-buscar" placeholder="Agregar un producto: nombre o código, y Enter si no está" autocomplete="off"><div class="resultados" id="cr-res" hidden></div></div>
      ${faltan.length ? '<label class="check"><input type="checkbox" name="resueltos"> Ya agregué lo que no estaba cargado</label>' : ''}
      <div class="fila fin"><button type="button" class="btn" data-cerrar>Cancelar</button><button class="btn primario">Guardar</button></div></form>`, { ancho: true });
    const pintar = () => {
      $('#cr-filas', m.el).innerHTML = `<thead><tr><th>Producto</th><th class="num">Entró</th></tr></thead><tbody>${filas.map((x, k) => `<tr><td>${esc(x.nombre)}${enBultos(numero(x.cantidad), bulto(x.producto_id)) ? `<div class="muted chico">${enBultos(numero(x.cantidad), bulto(x.producto_id))}</div>` : ''}</td>
        <td class="num"><input class="input pf-cant" data-k="${k}" value="${esc(x.cantidad)}" inputmode="decimal"></td></tr>`).join('') || '<tr><td class="muted">No entró ningún producto.</td></tr>'}</tbody>`;
      $$('[data-k]', $('#cr-filas', m.el)).forEach(i => { i.oninput = () => { filas[+i.dataset.k].cantidad = i.value; };
        i.onchange = () => { const x = filas[+i.dataset.k], n = cantidadConBultos(i.value, bulto(x.producto_id)); if (n >= 0) x.cantidad = escrito(n); pintar(); }; });
    };
    const sumar = p => {
      if (!cata.productos.some(x => x.id === p.id)) cata.productos.push(p);
      let k = filas.findIndex(x => x.producto_id === p.id);
      if (k < 0) k = filas.push({ producto_id: p.id, nombre: p.nombre, cantidad: '' }) - 1;
      inp.value = ''; res.hidden = true; pintar(); $(`[data-k="${k}"]`, $('#cr-filas', m.el)).focus();
    };
    const inp = $('#cr-buscar', m.el), res = $('#cr-res', m.el);
    let lista = [];
    inp.oninput = () => {
      const w = sinAcentos(inp.value).split(/\s+/).filter(Boolean);
      lista = w.length ? cata.productos.filter(p => { const s = sinAcentos(`${p.nombre} ${cat.codigosDe(p).join(' ')}`); return w.every(x => s.includes(x)); }).slice(0, 8) : [];
      res.hidden = !lista.length;
      res.innerHTML = lista.map((p, k) => `<button type="button" class="resultado" data-s="${k}"><span>${esc(p.nombre)}</span><span class="muted mono">${esc(p.codigo || '')}</span></button>`).join('');
      $$('[data-s]', res).forEach(b => b.onclick = () => sumar(lista[+b.dataset.s]));
    };
    inp.onkeydown = e => {
      if (e.key !== 'Enter') return;
      e.preventDefault();
      if (lista[0]) sumar(lista[0]);
      else if (inp.value.trim()) productoNoEncontrado(inp.value, { productos: cata.productos, categorias: cata.categorias, config: ctx.config, alElegir: sumar });
    };
    $('#f-cr', m.el).onsubmit = e => {
      e.preventDefault();
      const items = filas.map(x => ({ producto_id: x.producto_id, cantidad: x.cantidad === '' ? NaN : cantidadConBultos(x.cantidad, bulto(x.producto_id)) }));
      if (items.some(i => !(i.cantidad >= 0))) return aviso('Revisá las cantidades');
      const f = new FormData(e.target);
      correr(async () => {
        await llamar('corregir_recepcion', { p: { id: c.id, proveedor_id: f.get('proveedor') || null, resueltos: f.get('resueltos') === 'on', items } });
        m.cerrar(); aviso('Recepción corregida: el stock quedó ajustado', 'ok');
        await cat.actualizar(); ctx.recargar();
      });
    };
    pintar();
  });
}
