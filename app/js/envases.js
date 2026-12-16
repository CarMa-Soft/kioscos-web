// Envases retornables (módulo "envases": bidones, sifones, garrafas, cajones). Ver CLAUDE.md "Envases retornables".
// - La sección Envases: los tipos (el dueño los crea y edita), cuántos hay prestados, con depósito y vacíos en el negocio,
//   y quién tiene envases.
// - En la ficha del cliente (clientes.js): su saldo de envases y "Entregar / retirar".
// En cada entrega se anota cuántos LLENOS dejó y cuántos VACÍOS retiró: si son iguales es un canje y no cambia nada; si deja de
// más, la diferencia queda en comodato, con depósito o se vende (la forma del cliente o la del envase); si devuelve, baja
// primero lo prestado y después lo del depósito (se le devuelve la plata). La plata va a la caja del turno.
import { llamar } from './base.js';
import { $, $$, esc, plata, fecha, aviso, correr, modal, formaVisible } from './ui.js';

export const MODOS = { comodato: 'Comodato (préstamo)', deposito: 'Depósito (garantía)', venta: 'Venta del envase' };
const MODO_CORTO = { comodato: 'comodato', deposito: 'depósito', venta: 'venta' };
const entero = v => { const n = parseInt(String(v ?? '').trim(), 10); return Number.isFinite(n) ? n : 0; };
const s = (n, uno, varios) => `${n} ${n === 1 ? uno : varios}`;

// ---------- La sección Envases ----------

export async function pantallaEnvases(vista, ctx) {
  const admin = ctx.yo.rol === 'admin';
  const d = await llamar('envases');
  const tot = k => d.tipos.reduce((a, t) => a + +t[k], 0);
  vista.innerHTML = `<div class="cabecera"><div><h2>Envases</h2>
      <p class="muted">Bidones, sifones, garrafas y cajones: cuántos tienen los clientes y cuántos vacíos hay en el negocio.
        Para entregar o retirar envases de un cliente, entrá a su ficha en <a href="#/clientes">Clientes</a>.</p></div>
      ${admin ? '<div class="acciones"><button class="btn primario" id="nuevo">+ Nuevo envase</button></div>' : ''}</div>
    <div class="c-tarjetas">
      <div class="c-tarjeta azul"><span class="c-ico">🫙</span><div><div class="etq">Prestados (comodato)</div><div class="valor">${tot('comodato')}</div><div class="c-sub">en casa de los clientes</div></div></div>
      <div class="c-tarjeta violeta"><span class="c-ico">🔒</span><div><div class="etq">Con depósito</div><div class="valor">${tot('deposito')}</div><div class="c-sub">${plata(tot('plata_deposito'))} de garantía a devolver</div></div></div>
      <div class="c-tarjeta verde"><span class="c-ico">♻️</span><div><div class="etq">Vacíos en el negocio</div><div class="valor">${tot('vacios')}</div><div class="c-sub">retirados y todavía sin llenar</div></div></div>
    </div>
    <div class="tabla-caja"><table class="tabla">${d.tipos.length ? `<thead><tr><th>Envase</th><th>Si deja de más</th><th class="num">Depósito</th><th class="num">Venta</th>
        <th class="num">Prestados</th><th class="num">Con depósito</th><th class="num">Vacíos</th>${admin ? '<th></th>' : ''}</tr></thead><tbody>
      ${d.tipos.map(t => `<tr><td><b>${esc(t.nombre)}</b><div class="muted chico">${s(+t.clientes, 'cliente', 'clientes')}</div></td><td>${MODO_CORTO[t.modo]}</td>
        <td class="num">${+t.precio_deposito ? plata(t.precio_deposito) : '—'}</td><td class="num">${+t.precio_venta ? plata(t.precio_venta) : '—'}</td>
        <td class="num">${t.comodato}</td><td class="num">${t.deposito}${+t.plata_deposito ? `<div class="muted chico">${plata(t.plata_deposito)}</div>` : ''}</td>
        <td class="num"><b>${t.vacios}</b></td>
        ${admin ? `<td class="nowrap"><button class="btn chico" data-editar="${t.id}">Editar</button> <button class="btn chico" data-vacios="${t.id}" title="Compra de envases, mandados a llenar, rotos o diferencia de conteo">Vacíos ±</button></td>` : ''}</tr>`).join('')}</tbody>`
      : `<tbody><tr><td class="muted vacio">Todavía no hay envases.${admin ? ' Tocá "+ Nuevo envase" (por ejemplo: Bidón 20 L, Sifón 1,5 L, Garrafa 10 kg).' : ''}</td></tr></tbody>`}</table></div>
    <h3>Quién tiene envases</h3>
    <div class="tabla-caja"><table class="tabla">${d.clientes.length ? `<thead><tr><th>Cliente</th><th>Envase</th><th class="num">Prestados</th><th class="num">Con depósito</th></tr></thead><tbody>
      ${d.clientes.map(x => `<tr><td>${esc(x.cliente)}</td><td>${esc(x.tipo)}</td><td class="num">${x.comodato || ''}</td><td class="num">${x.deposito || ''}</td></tr>`).join('')}</tbody>`
      : '<tbody><tr><td class="muted vacio">Ningún cliente tiene envases.</td></tr></tbody>'}</table></div>`;
  if (!admin) return;
  $('#nuevo').onclick = () => formTipo(null, ctx.recargar, d.tipos.map(t => t.nombre));
  $$('[data-editar]', vista).forEach(b => b.onclick = () => formTipo(d.tipos.find(t => t.id === +b.dataset.editar), ctx.recargar));
  $$('[data-vacios]', vista).forEach(b => b.onclick = () => ajusteVacios(d.tipos.find(t => t.id === +b.dataset.vacios), ctx.recargar));
}

// Los envases más comunes, para elegir con un toque al crear uno (o se escribe otro nombre)
const SUGERIDOS = ['Bidón 20 L', 'Bidón 12 L', 'Bidón 10 L', 'Sifón 1,5 L', 'Sifón 2 L', 'Garrafa 10 kg', 'Garrafa 15 kg', 'Tubo de gas 45 kg',
  'Cajón de cerveza (12 × 1 L)', 'Cajón de gaseosa (vidrio)', 'Botella de vidrio 1 L', 'Damajuana 5 L'];

function formTipo(t, despues, existentes = []) {
  // los que el negocio ya tiene no se sugieren ("Bidón 20l" es "Bidón 20 L": sin espacios ni mayúsculas)
  const igual = n => n.toLowerCase().replace(/\s+/g, '');
  const ya = new Set(existentes.map(igual));
  const sugeridos = t ? [] : SUGERIDOS.filter(n => !ya.has(igual(n)));
  const m = modal(t ? `Editar ${t.nombre}` : 'Nuevo envase', `<form class="form" id="f-env">
    ${sugeridos.length ? `<label>Envase<select class="input" name="sugerido" autofocus><option value="" selected disabled>Elegí uno…</option>
      ${sugeridos.map(n => `<option value="${esc(n)}">${esc(n)}</option>`).join('')}<option value="otro">Otro (escribí el nombre)</option></select></label>` : ''}
    <label id="env-nombre" ${sugeridos.length ? 'hidden' : ''}>Nombre<input class="input" name="nombre" maxlength="60" ${sugeridos.length ? '' : 'autofocus'} value="${esc(t?.nombre || '')}" placeholder="Bidón 20 L"></label>
    <label>Si el cliente se queda con envases de más<select class="input" name="modo">
      ${Object.entries(MODOS).map(([v, x]) => `<option value="${v}" ${(t?.modo || 'comodato') === v ? 'selected' : ''}>${x}</option>`).join('')}</select></label>
    <p class="muted chico">Es lo que se propone; al entregar se puede cambiar, y cada cliente puede tener su forma habitual.</p>
    <div class="fila"><label class="crece">Depósito por envase<input class="input" name="precio_deposito" inputmode="decimal" value="${+t?.precio_deposito || ''}"></label>
      <label class="crece">Precio de venta del envase<input class="input" name="precio_venta" inputmode="decimal" value="${+t?.precio_venta || ''}"></label></div>
    ${t ? '<label class="check"><input type="checkbox" name="baja"> Dar de baja (no se entrega más; los que tienen los clientes siguen contando)</label>' : ''}
    <div class="fila fin"><button type="button" class="btn" data-cerrar>Cancelar</button><button class="btn primario">Guardar</button></div></form>`);
  // elegir uno de la lista pone su nombre; "Otro" muestra el campo para escribirlo
  const sel = $('[name=sugerido]', m.el), nombre = $('[name=nombre]', m.el);
  if (sel) sel.onchange = () => {
    const otro = sel.value === 'otro';
    $('#env-nombre', m.el).hidden = !otro;
    nombre.value = otro ? '' : sel.value;
    (otro ? nombre : $('[name=precio_deposito]', m.el)).focus();
  };
  $('#f-env', m.el).onsubmit = e => {
    if (!nombre.value.trim()) { e.preventDefault(); return aviso(sel ? 'Elegí un envase de la lista (o "Otro" y escribí el nombre)' : 'Escribí el nombre del envase'); }
    e.preventDefault();
    const f = new FormData(e.target);
    correr(async () => {
      await llamar('guardar_envase_tipo', { p: { id: t?.id, nombre: f.get('nombre'), modo: f.get('modo'),
        precio_deposito: f.get('precio_deposito'), precio_venta: f.get('precio_venta'), ...(f.get('baja') ? { activo: false } : {}) } });
      m.cerrar(); aviso('Envase guardado', 'ok'); despues();
    });
  };
}

function ajusteVacios(t, despues) {
  const m = modal(`Vacíos de ${t.nombre}`, `<form class="form" id="f-vac"><p>Hay <b>${t.vacios}</b> vacíos en el negocio.</p>
    <div class="fila"><label class="crece">Qué pasó<select class="input" name="signo">
        <option value="-1" data-c="Mandados a llenar">Mandados a llenar (restan)</option>
        <option value="1" data-c="Compra de envases">Compra de envases nuevos (suman)</option>
        <option value="-1" data-c="Rotos o perdidos">Rotos o perdidos (restan)</option>
        <option value="0" data-c="Diferencia de conteo">Diferencia de conteo</option></select></label>
      <label>Cantidad<input class="input" name="cantidad" inputmode="numeric" required autofocus></label></div>
    <label class="conteo" hidden>Contaste<input class="input" name="contados" inputmode="numeric"></label>
    <div class="fila fin"><button type="button" class="btn" data-cerrar>Cancelar</button><button class="btn primario">Guardar</button></div></form>`);
  const sel = $('[name=signo]', m.el), cant = $('[name=cantidad]', m.el), cont = $('[name=contados]', m.el);
  sel.onchange = () => { const conteo = sel.value === '0'; $('.conteo', m.el).hidden = !conteo; cant.closest('label').hidden = conteo; cant.required = !conteo; cont.required = conteo; };
  $('#f-vac', m.el).onsubmit = e => {
    e.preventDefault();
    const signo = +sel.value, op = sel.selectedOptions[0];
    const n = signo ? signo * entero(cant.value) : entero(cont.value) - +t.vacios;
    if (!n) return aviso(signo ? 'Poné la cantidad' : 'El conteo coincide: no hay nada que ajustar');
    correr(async () => {
      await llamar('ajuste_envases', { p_tipo_id: t.id, p_cantidad: n, p_concepto: op.dataset.c });
      m.cerrar(); aviso('Vacíos actualizados', 'ok'); despues();
    });
  };
}

// ---------- En la ficha del cliente ----------

// Arma el recuadro de envases del cliente dentro de "cont" (si el negocio tiene el módulo). alCambiar: rearmar la ficha.
export async function envasesDelCliente(cont, cliente, ctx, alCambiar) {
  if (!cont || !(ctx.negocio.modulos || []).includes('envases')) return;
  const e = await llamar('envases_cliente', { p_cliente_id: cliente.id });
  const con = e.saldos.filter(x => +x.comodato || +x.deposito);
  cont.innerHTML = `<div class="c-titulo"><span aria-hidden="true">🫙</span><h3>Envases</h3></div>
    <div class="env-cli">
      <p>${con.length ? con.map(x => `<b>${esc(x.tipo)}</b>: ${[+x.comodato ? s(+x.comodato, 'prestado', 'prestados') : '',
        +x.deposito ? `${x.deposito} con depósito (${plata(x.plata_deposito)})` : ''].filter(Boolean).join(' y ')}`).join(' · ') : 'No tiene envases del negocio.'}</p>
      <div class="fila">${e.saldos.some(x => x.tipo_id) ? '<button class="btn primario" id="env-mover">Entregar / retirar envases</button>' : '<span class="muted">No hay envases cargados (sección Envases).</span>'}
        <label class="chico">Forma habitual<select class="input" id="env-modo"><option value="">La de cada envase</option>
          ${Object.entries(MODOS).map(([v, x]) => `<option value="${v}" ${e.modo_envase === v ? 'selected' : ''}>${x}</option>`).join('')}</select></label></div>
      ${e.movimientos.length ? `<details><summary>Últimos movimientos de envases</summary><div class="tabla-caja c-tabla"><table class="tabla">
        <thead><tr><th>Fecha</th><th>Envase</th><th class="num">Dejó</th><th class="num">Retiró</th><th>Quedó</th><th class="num">Plata</th></tr></thead><tbody>
        ${e.movimientos.map(x => `<tr><td class="nowrap">${fecha(x.fecha)}<div class="muted chico">${esc(x.usuario)}</div></td><td>${esc(x.tipo)}</td>
          <td class="num">${x.entregados || ''}</td><td class="num">${x.retirados || ''}</td><td>${queQuedo(x)}</td>
          <td class="num nowrap">${+x.importe ? `${+x.importe > 0 ? '' : '−'}${plata(Math.abs(x.importe))}<div class="muted chico">${esc(formaVisible(x.forma || ''))}</div>` : ''}</td></tr>`).join('')}</tbody></table></div></details>` : ''}
    </div>`;
  $('#env-modo', cont).onchange = ev => correr(async () => {
    await llamar('modo_envase_cliente', { p_cliente_id: cliente.id, p_modo: ev.target.value || null });
    aviso('Forma habitual guardada', 'ok');
  });
  const b = $('#env-mover', cont);
  if (b) b.onclick = () => moverEnvases(cliente, e, alCambiar);
}

const queQuedo = x => [
  +x.comodato ? `${+x.comodato > 0 ? '+' : ''}${x.comodato} prestado${Math.abs(x.comodato) === 1 ? '' : 's'}` : '',
  +x.deposito ? `${+x.deposito > 0 ? '+' : ''}${x.deposito} con depósito` : '',
  +x.vendidos ? `${x.vendidos} vendido${+x.vendidos === 1 ? '' : 's'}` : '',
].filter(Boolean).join(', ') || (x.entregados === x.retirados ? 'canje' : '');

// Entregar llenos y/o retirar vacíos. Por defecto, canje: los vacíos se completan con lo mismo que los llenos.
async function moverEnvases(cliente, e, despues) {
  const caja = await llamar('estado_caja');
  const tipos = e.saldos;
  const m = modal(`Envases de ${cliente.nombre}`, `<form class="form" id="f-mov">
    <label>Envase<select class="input" name="tipo">${tipos.map(t => `<option value="${t.tipo_id}">${esc(t.tipo)}</option>`).join('')}</select></label>
    <div class="fila"><label class="crece">Llenos que dejó<input class="input grande" name="ent" inputmode="numeric" autofocus></label>
      <label class="crece">Vacíos que retiró<input class="input grande" name="ret" inputmode="numeric"></label></div>
    <p class="env-resumen" id="env-resumen"></p>
    <div class="env-modo" hidden><label>Los de más quedan<select class="input" name="modo">
      ${Object.entries(MODOS).map(([v, x]) => `<option value="${v}">${x}</option>`).join('')}</select></label></div>
    <label class="env-forma" hidden>Forma de pago<select class="input" name="forma">${(caja.formas_pago || ['Efectivo']).map(f => `<option>${esc(f)}</option>`).join('')}</select></label>
    <div class="fila fin"><button type="button" class="btn" data-cerrar>Cancelar</button><button class="btn primario">Guardar</button></div></form>`);
  const f = $('#f-mov', m.el), q = n => $(`[name=${n}]`, f);
  let retTocado = false;
  const tipo = () => tipos.find(t => t.tipo_id === +q('tipo').value);
  const pintar = () => {
    const t = tipo(), ent = entero(q('ent').value), ret = entero(q('ret').value), dif = ent - ret;
    let txt = '', plataTxt = 0;
    if (!ent && !ret) txt = 'Poné cuántos llenos dejó y cuántos vacíos retiró.';
    else if (!dif) txt = `Canje: ${s(ent, 'lleno', 'llenos')} por ${s(ret, 'vacío', 'vacíos')}. No cambia lo que tiene.`;
    else if (dif > 0) {
      const modo = q('modo').value;
      plataTxt = modo === 'deposito' ? dif * t.precio_deposito : modo === 'venta' ? dif * t.precio_venta : 0;
      txt = `Se queda con ${s(dif, 'envase', 'envases')} de más: ${MODO_CORTO[modo]}${plataTxt ? ` · cobrar ${plata(plataTxt)}` : ''}.`;
    } else {
      const devuelve = -dif, tiene = +t.comodato + +t.deposito;
      if (devuelve > tiene) txt = `⚠️ Devuelve ${devuelve} pero tiene ${tiene}.`;
      else {
        const delDep = Math.max(0, devuelve - +t.comodato);
        plataTxt = delDep && +t.deposito ? -Math.round(+t.plata_deposito * delDep / +t.deposito * 100) / 100 : 0;
        txt = `Devuelve ${s(devuelve, 'envase', 'envases')}${plataTxt ? ` · devolverle ${plata(-plataTxt)} del depósito` : ''}.`;
      }
    }
    $('#env-resumen', m.el).textContent = txt;
    $('.env-modo', m.el).hidden = !(dif > 0);
    $('.env-forma', m.el).hidden = !plataTxt;
  };
  const modoInicial = () => { q('modo').value = tipo()?.modo || 'comodato'; };
  modoInicial();
  q('tipo').onchange = () => { modoInicial(); pintar(); };
  q('ent').oninput = () => { if (!retTocado) q('ret').value = q('ent').value; pintar(); };   // canje, salvo que se cambie
  q('ret').oninput = () => { retTocado = true; pintar(); };
  q('modo').onchange = pintar;
  pintar();
  f.onsubmit = ev => {
    ev.preventDefault();
    const ent = entero(q('ent').value), ret = entero(q('ret').value);
    if (!ent && !ret) return aviso('Poné cuántos llenos dejó y cuántos vacíos retiró');
    correr(async () => {
      const r = await llamar('mover_envases', { p: { cliente_id: cliente.id, tipo_id: +q('tipo').value, entregados: ent, retirados: ret,
        modo: ent > ret ? q('modo').value : null, forma: q('forma').value } });
      m.cerrar();
      aviso(+r.importe ? `Envases guardados · ${+r.importe > 0 ? 'cobrado' : 'devuelto'} ${plata(Math.abs(r.importe))}` : 'Envases guardados', 'ok');
      despues();
    });
  };
}

// ---------- En Vender ----------

// Lo que Vender necesita: los tipos (precios y forma) y qué producto va en qué envase. Queda en memoria y en el aparato
// (kioscos.envases.<negocio>): si se corta internet, Vender y la hoja de ruta siguen con lo último que bajó, aunque la app se
// haya abierto sin señal.
let datosVenta = null;
export async function cargarParaVender(ctx) {
  if (!(ctx.negocio.modulos || []).includes('envases')) return (datosVenta = null);
  const clave = 'kioscos.envases.' + ctx.negocio.id;
  try {
    const [e, mapa] = await Promise.all([llamar('envases'), llamar('productos_con_envase')]);
    datosVenta = { tipos: e.tipos, mapa };
    try { localStorage.setItem(clave, JSON.stringify(datosVenta)); } catch { /* sin lugar */ }
  } catch {   // sin internet: lo último que bajó (en memoria o en el aparato)
    if (!datosVenta) try { datosVenta = JSON.parse(localStorage.getItem(clave) || 'null'); } catch { /* nada */ }
  }
  return datosVenta;
}

// Los tipos de envase que bajó cargarParaVender (para el reparto)
export const tiposDeEnvase = () => datosVenta?.tipos || [];

// Los envases de los productos de la venta: { tipo_id: llenos } (cantidades enteras; los productos por peso no llevan envase)
export function envasesDeLaVenta(items) {
  if (!datosVenta) return {};
  const llenos = {};
  for (const i of items) {
    const t = i.producto_id && !i.por_peso && datosVenta.mapa[i.producto_id];
    if (t) llenos[t] = (llenos[t] || 0) + Math.round(+i.cantidad || 0);
  }
  return llenos;
}

// Antes de cobrar, si la venta lleva envases: cuántos llenos deja (los de los productos) y cuántos vacíos retira (de entrada,
// los mismos: canje), y en qué queda la diferencia. Devuelve null (volver a la venta) o
// { envases: [{ tipo_id, entregados, retirados, modo }], cargos: [{ nombre, importe }] }: los cargos (depósito o venta del
// envase) se suman a la venta como renglones. Si devuelve envases con depósito, esa plata sale de la caja (lo hace la base).
export function elegirEnvasesVenta(items, cliente, previo = []) {
  const llenos = envasesDeLaVenta(items);
  const ids = Object.keys(llenos).map(Number).filter(id => llenos[id] > 0 || previo.some(p => p.tipo_id === id));
  const tipos = ids.map(id => datosVenta?.tipos.find(t => t.id === id)).filter(Boolean);
  if (!tipos.length) return Promise.resolve({ envases: [], cargos: [] });
  return new Promise(resolver => {
    let listo = false, m = null;
    const fin = v => { if (listo) return; listo = true; m?.cerrar(); resolver(v); };
    m = modal('Envases', `<form class="form" id="f-env-venta">
      <p class="muted">${cliente ? `Para <b>${esc(cliente.nombre)}</b>.` : 'Sin cliente: solo canje o venta del envase (para prestar o cobrar depósito, elegí el cliente).'}
        Los vacíos arrancan igual a los llenos (canje).</p>
      ${tipos.map(t => { const pv = previo.find(p => p.tipo_id === t.id); return `<fieldset class="env-venta" data-tipo="${t.id}"><legend>${esc(t.nombre)}</legend>
        <div class="fila"><label class="crece">Llenos que deja<input class="input" name="ent" inputmode="numeric" value="${llenos[t.id] || 0}"></label>
          <label class="crece">Vacíos que retira<input class="input" name="ret" inputmode="numeric" value="${pv ? pv.retirados : llenos[t.id] || 0}"></label>
          <label class="crece env-modo" hidden>Los de más<select class="input" name="modo">
            ${Object.entries(MODOS).filter(([v]) => cliente || v === 'venta').map(([v, x]) => `<option value="${v}" ${(pv?.modo || (cliente ? t.modo : 'venta')) === v ? 'selected' : ''}>${x}</option>`).join('')}</select></label></div>
        <p class="env-resumen"></p></fieldset>`; }).join('')}
      <div class="fila fin"><button type="button" class="btn" data-cerrar>Volver a la venta</button><button class="btn primario" id="env-seguir">Seguir al cobro</button></div></form>`,
      { alCerrar: () => fin(null) });
    const calcular = () => {
      let ok = true; const envases = [], cargos = [];
      for (const fs of $$('.env-venta', m.el)) {
        const t = tipos.find(x => x.id === +fs.dataset.tipo), q = n => $(`[name=${n}]`, fs);
        const ent = Math.max(0, entero(q('ent').value)), ret = Math.max(0, entero(q('ret').value)), dif = ent - ret, modo = q('modo').value;
        $('.env-modo', fs).hidden = !(dif > 0);
        let txt = '';
        if (!ent && !ret) txt = 'No deja ni retira.';
        else if (!dif) txt = `Canje: ${s(ent, 'lleno', 'llenos')} por ${s(ret, 'vacío', 'vacíos')}.`;
        else if (dif > 0) {
          const imp = modo === 'deposito' ? dif * t.precio_deposito : modo === 'venta' ? dif * t.precio_venta : 0;
          if (modo !== 'comodato' && !(+imp > 0)) { txt = `⚠️ "${t.nombre}" no tiene precio de ${modo === 'venta' ? 'venta' : 'depósito'} (sección Envases).`; ok = false; }
          else {
            txt = `Se queda con ${s(dif, 'envase', 'envases')} de más: ${MODO_CORTO[modo]}${imp ? ` · se suma ${plata(imp)} a la venta` : ''}.`;
            if (imp) cargos.push({ nombre: `${modo === 'venta' ? 'Envase' : 'Depósito'} ${t.nombre}${dif > 1 ? ` ×${dif}` : ''}`, importe: Math.round(imp * 100) / 100 });
          }
        } else if (!cliente) { txt = '⚠️ Para que devuelva envases, elegí el cliente.'; ok = false; }
        else txt = `Devuelve ${s(-dif, 'envase', 'envases')}: se descuentan de lo que tiene (si tenía depósito, se le devuelve de la caja).`;
        $('.env-resumen', fs).textContent = txt;
        if (ent || ret) envases.push({ tipo_id: t.id, entregados: ent, retirados: ret, modo: dif > 0 ? modo : null });
      }
      $('#env-seguir', m.el).disabled = !ok;
      return { ok, envases, cargos };
    };
    // si cambian los llenos y los vacíos estaban iguales (canje), los vacíos siguen a los llenos
    $$('.env-venta', m.el).forEach(fs => {
      const ent = $('[name=ent]', fs), ret = $('[name=ret]', fs); let antes = ent.value;
      ent.oninput = () => { if (ret.value === antes) ret.value = ent.value; antes = ent.value; calcular(); };
      ret.oninput = calcular; $('[name=modo]', fs).onchange = calcular;
    });
    calcular();
    $('#env-seguir', m.el).focus();
    $('#f-env-venta', m.el).onsubmit = ev => { ev.preventDefault(); const r = calcular(); if (r.ok) fin({ envases: r.envases, cargos: r.cargos }); };
  });
}
