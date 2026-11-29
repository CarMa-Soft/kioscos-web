// Reparto (módulo "reparto": sodería, agua, gas, bebidas). Ver CLAUDE.md "Reparto".
// - La sección Reparto: los recorridos (zona y días de visita, con su repartidor) y, adentro de cada uno, sus clientes en el
//   orden en que se visitan, con su pedido fijo. Crear recorridos y cambiar el orden: solo el dueño.
// - El pedido fijo de un cliente ("lo de siempre"): lo que se le lleva en cada visita.
// - En la ficha del cliente (clientes.js): en qué recorrido está y su pedido fijo.
import { llamar } from './base.js';
import * as cat from './catalogo.js';
import { $, $$, esc, cant, numero, aviso, correr, modal, confirmar, subpantalla, tarjeta } from './ui.js';

const DIAS = ['', 'Lunes', 'Martes', 'Miércoles', 'Jueves', 'Viernes', 'Sábado', 'Domingo'];
const DIA_CORTO = ['', 'lun', 'mar', 'mié', 'jue', 'vie', 'sáb', 'dom'];
const hoyDia = () => ((new Date().getDay() + 6) % 7) + 1;   // 1 lunes … 7 domingo
export const textoDias = d => !d?.length ? 'sin días' : d.length === 7 ? 'todos los días' : d.map(x => DIA_CORTO[x]).join(', ');
export const textoPedido = p => p?.length ? p.map(x => `${cant(x.cantidad)} ${x.nombre}`).join(', ') : '';

// ---------- La sección Reparto ----------

export async function pantallaReparto(vista, ctx) {
  const admin = ctx.yo.rol === 'admin';
  let sub = null;
  const lista = await llamar('recorridos');
  const hoy = hoyDia();
  const deHoy = lista.filter(r => r.dias.includes(hoy));
  vista.innerHTML = `<div class="cabecera"><div><h2>Reparto</h2>
      <p class="muted">Los recorridos con sus clientes en el orden en que se visitan y lo que se lleva a cada uno (el pedido fijo).
        Hoy es ${DIAS[hoy].toLowerCase()}: ${deHoy.length ? `toca${deHoy.length === 1 ? '' : 'n'} <b>${deHoy.map(r => esc(r.nombre)).join(', ')}</b>` : 'no toca ningún recorrido'}.</p></div>
      ${admin ? '<div class="acciones"><button class="btn primario" id="nuevo">+ Nuevo recorrido</button></div>' : ''}</div>
    <div class="rp-lista">${lista.length ? lista.map(r => `<div class="rp-tarjeta ${r.dias.includes(hoy) ? 'hoy' : ''}" data-id="${r.id}">
        <div class="rp-nombre">${esc(r.nombre)}${r.dias.includes(hoy) ? ' <span class="rp-hoy">hoy</span>' : ''}</div>
        <div class="muted">${esc(textoDias(r.dias))} · ${r.clientes} cliente${r.clientes === 1 ? '' : 's'}${r.repartidor ? ` · ${esc(r.repartidor)}` : ''}</div></div>`).join('')
      : `<p class="muted">Todavía no hay recorridos.${admin ? ' Tocá "+ Nuevo recorrido" (por ejemplo: "Centro", martes y viernes).' : ''}</p>`}</div>`;
  if (admin) $('#nuevo').onclick = () => formRecorrido(null, ctx, r => abrir(r.id));
  $$('.rp-tarjeta', vista).forEach(el => tarjeta(el, () => abrir(+el.dataset.id)));

  // El recorrido: sus clientes en orden. "← Reparto", "atrás" y Esc vuelven a la lista.
  function abrir(id) {
    correr(async () => {
      const r = await llamar('recorrido', { p_id: id });
      const ids = r.clientes.map(c => c.id);
      vista.innerHTML = `<div class="cabecera"><div><button class="link cf-volver" id="volver">← Reparto</button><h2>${esc(r.nombre)}</h2>
          <p class="muted">${esc(textoDias(r.dias))}${r.repartidor ? ` · reparte ${esc(r.repartidor)}` : ''} · ${r.clientes.length} cliente${r.clientes.length === 1 ? '' : 's'}</p></div>
        ${admin ? '<div class="acciones"><button class="btn primario" id="agregar">+ Agregar cliente</button><button class="btn" id="editar">Editar recorrido</button></div>' : ''}</div>
        <ol class="rp-clientes">${r.clientes.map((c, k) => `<li data-id="${c.id}">
          <div class="rp-cli"><b>${esc(c.nombre)}</b>${c.activo ? '' : ' <span class="muted">(dado de baja)</span>'}
            <div class="muted chico">${[c.direccion, c.telefono].filter(Boolean).map(esc).join(' · ') || 'sin dirección'}${c.notas ? ' · ' + esc(c.notas) : ''}</div>
            <div class="chico">${c.pedido.length ? `🧾 ${esc(textoPedido(c.pedido))}` : '<span class="muted">sin pedido fijo</span>'}</div></div>
          <div class="rp-acc"><button class="btn chico" data-pedido="${c.id}">Pedido fijo</button>
            ${admin ? `<button class="btn chico" data-subir="${k}" ${k ? '' : 'disabled'} title="Antes">↑</button><button class="btn chico" data-bajar="${k}" ${k < ids.length - 1 ? '' : 'disabled'} title="Después">↓</button>
            <button class="btn chico peligro" data-sacar="${k}" title="Sacar del recorrido">✕</button>` : ''}</div></li>`).join('')}</ol>
        ${r.clientes.length ? '' : `<p class="muted">Este recorrido todavía no tiene clientes.${admin ? ' Tocá "+ Agregar cliente".' : ''}</p>`}`;
      window.scrollTo(0, 0);
      if (!sub) sub = subpantalla(() => { sub = null; ctx.recargar(); });
      $('#volver').onclick = () => sub.cerrar();
      const otraVez = () => abrir(id);
      const guardarOrden = nuevos => correr(async () => { await llamar('ordenar_recorrido', { p_id: id, p_clientes: nuevos }); otraVez(); });
      $$('[data-pedido]', vista).forEach(b => b.onclick = () => {
        const c = r.clientes.find(x => x.id === +b.dataset.pedido);
        formPedidoFijo(c, c.pedido, otraVez);
      });
      if (!admin) return;
      $('#editar').onclick = () => formRecorrido(r, ctx, otraVez);
      $('#agregar').onclick = () => elegirCliente(ids, c => guardarOrden([...ids, c.id]));
      $$('[data-subir]', vista).forEach(b => b.onclick = () => { const k = +b.dataset.subir, n = [...ids]; [n[k - 1], n[k]] = [n[k], n[k - 1]]; guardarOrden(n); });
      $$('[data-bajar]', vista).forEach(b => b.onclick = () => { const k = +b.dataset.bajar, n = [...ids]; [n[k + 1], n[k]] = [n[k], n[k + 1]]; guardarOrden(n); });
      $$('[data-sacar]', vista).forEach(b => b.onclick = async () => {
        const k = +b.dataset.sacar;
        if (!await confirmar('Sacar del recorrido', `¿Sacar a ${r.clientes[k].nombre} de ${r.nombre}? El cliente y su pedido fijo quedan.`, 'Sacar')) return;
        guardarOrden(ids.filter((_, j) => j !== k));
      });
    });
  }
}

function formRecorrido(r, ctx, despues) {
  const rep = ctx.usuarios || [];
  const m = modal(r ? `Editar ${r.nombre}` : 'Nuevo recorrido', `<form class="form" id="f-rec">
    <label>Nombre<input class="input" name="nombre" maxlength="60" required autofocus value="${esc(r?.nombre || '')}" placeholder="Centro"></label>
    <fieldset class="rp-dias"><legend>Días de visita</legend>${DIAS.slice(1).map((d, k) => `<label class="check"><input type="checkbox" name="dia" value="${k + 1}" ${r?.dias.includes(k + 1) ? 'checked' : ''}> ${d}</label>`).join('')}</fieldset>
    <label>Repartidor <span class="muted">(opcional)</span><select class="input" name="repartidor"><option value="">Sin asignar</option>
      ${rep.map(u => `<option value="${u.id}" ${r?.repartidor_id === u.id ? 'selected' : ''}>${esc(u.nombre)}</option>`).join('')}</select></label>
    ${r ? '<label class="check"><input type="checkbox" name="baja"> Dar de baja el recorrido (los clientes y sus pedidos fijos quedan)</label>' : ''}
    <div class="fila fin"><button type="button" class="btn" data-cerrar>Cancelar</button><button class="btn primario">Guardar</button></div></form>`);
  $('#f-rec', m.el).onsubmit = e => {
    e.preventDefault();
    const f = new FormData(e.target);
    correr(async () => {
      const g = await llamar('guardar_recorrido', { p: { id: r?.id, nombre: f.get('nombre'), dias: f.getAll('dia').map(Number),
        repartidor_id: f.get('repartidor') ? +f.get('repartidor') : null, ...(f.get('baja') ? { activo: false } : {}) } });
      m.cerrar(); aviso('Recorrido guardado', 'ok');
      if (f.get('baja')) return ctx.recargar();
      despues(g);
    });
  };
}

// Elegir un cliente para agregar al recorrido (los que no están)
async function elegirCliente(yaEstan, alElegir) {
  const todos = (await llamar('clientes')).filter(c => c.activo !== false && !yaEstan.includes(c.id));
  const m = modal('Agregar cliente', `<input class="input" id="rp-buscar" placeholder="Buscá por nombre o dirección" autocomplete="off" autofocus>
    <div class="rp-elegir" id="rp-res"></div><div class="fila fin"><button type="button" class="btn" data-cerrar>Cancelar</button></div>`);
  const pintar = () => {
    const q = $('#rp-buscar', m.el).value.trim().toLowerCase();
    const ver = todos.filter(c => !q || `${c.nombre} ${c.direccion || ''}`.toLowerCase().includes(q)).slice(0, 40);
    $('#rp-res', m.el).innerHTML = ver.length ? ver.map(c => `<button type="button" class="rp-op" data-id="${c.id}"><b>${esc(c.nombre)}</b>
      <span class="muted chico">${esc(c.direccion || '')}</span></button>`).join('') : '<p class="muted">No hay clientes para agregar. Los clientes se crean en Clientes.</p>';
    $$('.rp-op', m.el).forEach(b => b.onclick = () => { m.cerrar(); alElegir(todos.find(c => c.id === +b.dataset.id)); });
  };
  $('#rp-buscar', m.el).oninput = pintar;
  pintar();
}

// ---------- Pedido fijo ----------

export function formPedidoFijo(cliente, pedido, despues) {
  let filas = (pedido || []).map(x => ({ producto_id: x.producto_id, nombre: x.nombre, cantidad: +x.cantidad }));
  const m = modal(`Pedido fijo de ${cliente.nombre}`, `<p class="muted">Lo que se le lleva en cada visita. Se puede cambiar en la entrega.</p>
    <div id="pf-filas"></div>
    <label class="pf-buscar">Agregar producto<input class="input" id="pf-buscar" placeholder="Buscá por nombre o código" autocomplete="off"></label>
    <div class="rp-elegir" id="pf-res"></div>
    <div class="fila fin"><button type="button" class="btn" data-cerrar>Cancelar</button><button class="btn primario" id="pf-guardar">Guardar</button></div>`, { ancho: true });
  const pintar = () => {
    $('#pf-filas', m.el).innerHTML = filas.length ? `<table class="tabla"><tbody>${filas.map((f, k) => `<tr><td>${esc(f.nombre)}</td>
      <td class="num"><input class="input pf-cant" data-k="${k}" inputmode="decimal" value="${f.cantidad}"></td>
      <td><button type="button" class="btn chico peligro" data-quitar="${k}">✕</button></td></tr>`).join('')}</tbody></table>`
      : '<p class="muted">Sin pedido fijo.</p>';
    $$('.pf-cant', m.el).forEach(i => i.oninput = () => { filas[+i.dataset.k].cantidad = numero(i.value); });
    $$('[data-quitar]', m.el).forEach(b => b.onclick = () => { filas.splice(+b.dataset.quitar, 1); pintar(); });
  };
  const buscar = () => {
    const q = $('#pf-buscar', m.el).value.trim();
    const res = q ? (cat.porCodigoDeBarras(q) ? [cat.porCodigoDeBarras(q)] : cat.buscar(q, 8)) : [];
    $('#pf-res', m.el).innerHTML = res.map(p => `<button type="button" class="rp-op" data-id="${p.id}"><b>${esc(p.nombre)}</b></button>`).join('');
    $$('#pf-res .rp-op', m.el).forEach(b => b.onclick = () => {
      const p = cat.producto(+b.dataset.id);
      const ya = filas.find(f => f.producto_id === p.id);
      if (ya) ya.cantidad += 1; else filas.push({ producto_id: p.id, nombre: p.nombre, cantidad: 1 });
      $('#pf-buscar', m.el).value = ''; $('#pf-res', m.el).innerHTML = ''; pintar(); $('#pf-buscar', m.el).focus();
    });
  };
  $('#pf-buscar', m.el).oninput = buscar;
  $('#pf-guardar', m.el).onclick = () => {
    if (filas.some(f => !(f.cantidad > 0))) return aviso('Revisá las cantidades');
    correr(async () => {
      await llamar('guardar_pedido_fijo', { p_cliente_id: cliente.id, p_items: filas.map(f => ({ producto_id: f.producto_id, cantidad: f.cantidad })) });
      m.cerrar(); aviso('Pedido fijo guardado', 'ok'); despues();
    });
  };
  pintar();
  $('#pf-buscar', m.el).focus();
}

// ---------- En la ficha del cliente ----------

export async function repartoDelCliente(cont, cliente, ctx, alCambiar) {
  if (!cont || !(ctx.negocio.modulos || []).includes('reparto')) return;
  const r = await llamar('reparto_cliente', { p_cliente_id: cliente.id });
  cont.innerHTML = `<div class="c-titulo"><span aria-hidden="true">🚚</span><h3>Reparto</h3></div>
    <div class="env-cli"><p>${r.recorridos.length ? r.recorridos.map(x => `<b>${esc(x.nombre)}</b> (${esc(textoDias(x.dias))}) · ${x.orden}.º de ${x.de}`).join(' · ')
      : 'No está en ningún recorrido.' + (ctx.yo.rol === 'admin' ? ' Se agrega desde Reparto.' : '')}</p>
      <p>${r.pedido.length ? `Pedido fijo: <b>${esc(textoPedido(r.pedido))}</b>` : '<span class="muted">Sin pedido fijo.</span>'}</p>
      <div class="fila"><button class="btn" id="rp-pedido">${r.pedido.length ? 'Cambiar pedido fijo' : 'Anotar pedido fijo'}</button></div></div>`;
  $('#rp-pedido', cont).onclick = () => formPedidoFijo(cliente, r.pedido, alCambiar);
}
