// Reparto (módulo "reparto": sodería, agua, gas, bebidas). Ver CLAUDE.md "Reparto".
// - La sección Reparto: los recorridos (zona y días de visita, con su repartidor) y, adentro de cada uno, sus clientes en el
//   orden en que se visitan, con su pedido fijo. Crear recorridos y cambiar el orden: solo el dueño.
// - El pedido fijo de un cliente ("lo de siempre"): lo que se le lleva en cada visita.
// - En la ficha del cliente (clientes.js): en qué recorrido está y su pedido fijo.
import { llamar, sinRed, ErrorBase } from './base.js';
import * as sc from './sinconexion.js';
import * as cat from './catalogo.js';
import { $, $$, esc, cant, plata, numero, aviso, correr, modal, confirmar, subpantalla, tarjeta, telefonoWhatsApp, enBultos, cantidadConBultos, textoBotonBulto, sumarBulto } from './ui.js';
import { cargarParaVender, envasesDeLaVenta, tiposDeEnvase, MODOS } from './envases.js';
import { formCliente, IVA } from './clientes.js';
import { pdfNotaPedido, pdfHojaDeCarga, pdfRemitos, sePuedeCompartir, precargarPdf } from './informes_pdf.js';

const DIAS = ['', 'Lunes', 'Martes', 'Miércoles', 'Jueves', 'Viernes', 'Sábado', 'Domingo'];
const DIA_CORTO = ['', 'lun', 'mar', 'mié', 'jue', 'vie', 'sáb', 'dom'];
const hoyDia = () => ((new Date().getDay() + 6) % 7) + 1;   // 1 lunes … 7 domingo
export const textoDias = d => !d?.length ? 'sin días' : d.length === 7 ? 'todos los días' : d.map(x => DIA_CORTO[x]).join(', ');
export const textoPedido = p => p?.length ? p.map(x => { const b = enBultos(x.cantidad, x.bulto ?? cat.producto(x.producto_id)?.bulto);
  return `${b ? `${b} (${cant(x.cantidad)})` : cant(x.cantidad)} ${x.nombre}${x.sin_cargo ? ' sin cargo' : ''}`; }).join(', ') : '';

// ---------- La sección Reparto ----------

// Cada parte de la pantalla de Reparto en su recuadro: ícono, título con cuántas hay, qué es y (si hay) un botón propio.
const seccion = (clase, icono, titulo, n, que, cuerpo, accion = '') => `<section class="rp-sec rp-sec-${clase}">
    <div class="rp-sec-cab"><div><h3><span aria-hidden="true">${icono}</span> ${titulo} <span class="rp-cuenta">${n}</span></h3>
      <p class="muted chico">${que}</p></div>${accion}</div>${cuerpo}</section>`;

const VER_RENDIDAS = 3;   // en la pantalla de Reparto; las demás, en "Ver todas"

export async function pantallaReparto(vista, ctx) {
  const admin = ctx.yo.rol === 'admin';
  let sub = null;
  iniciarCola(ctx);
  // Con señal: lo de la base, y queda guardado en el celular (sacarFoto). Sin señal: lo último guardado, con lo que se marcó y
  // vendió en este celular encima (fotoConLoLocal). Lo que necesita la base se ve, pero desactivado.
  let lista, sal, pedidos, foto = null;
  const usarFoto = () => { foto = fotoConLoLocal(); if (foto) ({ lista, sal, pedidos } = foto); return !!foto; };
  if (sinSenalYa() && !forzarRed) { if (!usarFoto()) return sinSenal(); }
  else {
    try {
      [lista, sal, pedidos] = await Promise.all([llamar('recorridos'), llamar('salidas'), llamar('pedidos_reparto')]);
      sacarFoto(ctx, [lista, sal, pedidos]).catch(() => {});
    } catch (e) {
      if (e.codigo !== 'red') throw e;
      sc.marcarSinConexion();
      if (!usarFoto()) return sinSenal();
    } finally { forzarRed = false; }
  }
  const hoy = hoyDia();
  const deHoy = lista.filter(r => r.dias.includes(hoy));
  const salidaDe = id => sal.hoy.find(h => h.id === id)?.salida_id;
  const listas = sal.salidas.filter(s => s.estado === 'abierta' && s.paradas && !s.pendientes && !s.con_carga);   // todo marcado: falta rendir (con carga: se rinde desde la hoja)
  const calle = sal.salidas.filter(s => s.estado === 'abierta' && !listas.includes(s));          // el repartidor está repartiendo
  const otras = sal.salidas.filter(s => s.estado !== 'abierta');                                   // rendidas (las últimas)
  const sueltos = pedidos.filter(p => p.estado === 'pendiente' && p.primero);                      // sin recorrido: salen con "Salir con pedidos"
  const compartible = sePuedeCompartir();                                                            // el celular deja mandar el PDF
  if (compartible && pedidos.length && !foto) precargarPdf();
  const tarjetaSalida = s => {
    const listo = listas.includes(s);
    return `<div class="rp-tarjeta rp-salida ${s.estado}" data-salida="${s.id}">
        <div class="rp-cab"><span class="rp-nombre">${s.con_carga ? '🚛 ' : ''}${s.envio ? (s.con_carga ? 'Venta en la calle' : '🚚 Envío') : esc(s.recorrido || 'Salida')}</span>${s.estado === 'rendida' ? '<span class="rp-hoy rendida">rendida</span>' : listo ? '<span class="rp-hoy falta">falta rendir</span>' : '<span class="rp-hoy">en la calle</span>'}</div>
        <div class="muted chico">${fechaCorta(s.fecha)}${s.envio && s.creado ? ' · ' + new Date(s.creado).toLocaleTimeString('es-AR', { hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }) + ' hs' : ''}${s.repartidor ? ` · ${esc(s.repartidor)}` : ''}</div>
        <div class="rp-det">${s.paradas ? `<span>📍 ${s.paradas - s.pendientes} de ${s.paradas} paradas</span>` : ''}${s.con_carga ? `<span>🛒 ${s.ventas_calle} venta${s.ventas_calle === 1 ? '' : 's'} en la calle</span>` : ''}<span>💵 ${plata(s.efectivo)} en efectivo</span></div>
        ${s.estado === 'abierta' ? `<div class="fila rp-pie">${listo ? '<span class="rp-falta">✔ Todo marcado</span>' : `<button class="btn chico" data-red data-sumar="${s.id}" title="Un pedido que llegó mientras reparte: le aparece en la hoja de ruta">+ Sumarle un pedido</button>`}
          <button class="btn chico ${listo ? 'primario' : ''}" data-ir-salida="${s.id}">${listo && admin ? 'Abrir y rendir ›' : 'Abrir ›'}</button></div>` : ''}</div>`;
  };
  vista.innerHTML = `<div class="cabecera"><div><h2>Reparto</h2>
      <p class="muted">Hoy es ${DIAS[hoy].toLowerCase()}: ${deHoy.length ? `toca${deHoy.length === 1 ? '' : 'n'} <b>${deHoy.map(r => esc(r.nombre)).join(', ')}</b>` : 'no toca ningún recorrido'}.
        Para salir a repartir, tocá <b>Salir</b>: se arma la hoja de ruta con los clientes en orden y lo que se lleva a cada uno.</p></div>
      <div class="acciones"><button class="btn primario" id="rp-nuevo-pedido" title="Anotar un pedido de un cliente: entra solo en la hoja de ruta (también sin señal)">+ Pedido</button>
        <button class="btn" id="rp-envio" data-red title="Salir ya a llevar algo (una garrafa): una hoja de ruta sin recorrido">🚚 Envío rápido</button>
        <button class="btn" id="rp-salir-vender" data-red title="El vehículo sale con mercadería para vender en la calle (y los pedidos que quieras): baja del stock al salir">🚛 Salir a vender</button>
        </div></div>
    ${foto ? avisoFoto(foto.cuando) : ''}
    <div id="rp-cola"></div>
    ${pedidos.length ? seccion('pedidos', '📦', 'Pedidos para repartir', pedidos.length, 'Lo que hay que llevar: entra solo en la hoja de ruta cuando sale el repartidor.',
      `<div class="rp-lista">${pedidos.map(p => `<div class="rp-tarjeta rp-pedido-t">
        <div class="rp-cab"><span class="rp-nombre">${esc(p.cliente)}</span>${estadoPedido(p)}</div>
        <div class="muted chico">N.º ${p.numero} · ${p.primero ? `🚀 ${p.fecha ? fechaCorta(p.fecha) : 'cuanto antes'}` : `${p.fecha ? fechaCorta(p.fecha) : 'próximo reparto'} · ${esc(p.recorrido)}`}${p.por ? ` · tomó ${esc(p.por)}` : ''}</div>
        <div class="rp-det">📦 ${esc(textoPedido(p.items))}</div><div class="chico">Total <b>${plata(p.total)}</b></div>${p.nota ? `<div class="muted chico">📝 ${esc(p.nota)}</div>` : ''}
        <div class="fila">${marcado(p) ? '' : `<button class="btn chico" data-red data-ed-pedido="${p.id}">Cambiar</button><button class="btn chico peligro" data-red data-cancelar-pedido="${p.id}">Cancelar</button>`}
          <button class="btn chico" data-pdf-pedido="${p.id}" title="Nota de pedido en PDF">📄</button>${compartible ? `<button class="btn chico" data-compartir-pedido="${p.id}" title="Mandarle la nota de pedido en PDF (WhatsApp, mail…)">📤</button>` : ''}${p.telefono ? `<button class="btn chico" data-wa-pedido="${p.id}" title="Mandarle el pedido por WhatsApp">💬</button>` : ''}</div></div>`).join('')}</div>`,
      sueltos.length ? '<button class="btn primario chico" id="rp-salir-pedidos" data-red title="Elegir los pedidos que salen ahora, en el orden de la vuelta: se arma la hoja de ruta, la hoja de carga y los remitos">🚚 Salir con pedidos</button>' : '') : ''}
    ${calle.length ? seccion('calle', '🛵', 'En la calle ahora', calle.length, 'Repartidores que están repartiendo: se les puede sumar un pedido.',
      `<div class="rp-lista">${calle.map(tarjetaSalida).join('')}</div>`) : ''}
    ${listas.length ? seccion('rendir', '💵', 'Para rendir', listas.length, 'Ya marcaron todas las paradas: falta contar la plata y pasar las ventas a la caja.',
      `${admin && listas.length > 1 ? `<div class="rp-juntas"><span>📋 <b>${listas.length} hojas de ruta para rendir</b>
        <span class="muted">(${esc([...new Set(listas.map(s => s.repartidor || 'sin repartidor'))].join(', '))})</span></span>
        <button class="btn primario" id="rp-rendir-juntas" data-red>Rendirlas juntas ›</button></div>` : ''}
      <div class="rp-lista">${listas.map(tarjetaSalida).join('')}</div>`) : ''}
    ${seccion('recorridos', '🗺️', 'Recorridos', lista.length, 'Los clientes fijos de cada día de reparto, en orden.',
    `<div class="rp-lista">${lista.length ? lista.map(r => `<div class="rp-tarjeta ${r.dias.includes(hoy) ? 'hoy' : ''}" data-id="${r.id}">
        <div class="rp-nombre">${esc(r.nombre)}${r.dias.includes(hoy) ? ' <span class="rp-hoy">hoy</span>' : ''}</div>
        <div class="muted">${esc(textoDias(r.dias))} · ${r.clientes} cliente${r.clientes === 1 ? '' : 's'}${r.repartidor ? ` · ${esc(r.repartidor)}` : ''}</div>
        ${r.dias.includes(hoy) ? `<div class="fila"><button class="btn primario chico" data-red data-salir="${r.id}">${salidaDe(r.id) ? 'Abrir la hoja de ruta' : 'Salir'}</button></div>` : ''}</div>`).join('')
      : `<p class="muted">Todavía no hay recorridos.${admin ? ' Tocá "+ Nuevo recorrido" (por ejemplo: "Centro", martes y viernes).' : ''}</p>`}</div>`, admin ? '<button class="btn chico" id="nuevo" data-red>+ Nuevo recorrido</button>' : '')}
    ${otras.length ? seccion('rendidas', '🗒️', 'Hojas de ruta rendidas', otras.length, `${otras.length > VER_RENDIDAS ? `Las ${VER_RENDIDAS} últimas de la semana.` : 'Las de la semana.'} Tocá una para ver el detalle; las anteriores, en "Ver todas".`,
      `<div class="rp-lista">${otras.slice(0, VER_RENDIDAS).map(tarjetaSalida).join('')}</div>`, '<button class="btn chico" id="rp-ver-rendidas" data-red>Ver todas ›</button>') : ''}`;
  pintarCola($('#rp-cola'));
  if (foto) {   // sin señal: lo que necesita la base, desactivado
    $$('[data-red]', vista).forEach(b => { b.disabled = true; b.title = 'Necesita señal'; });
    $('#rp-reintentar').onclick = () => { forzarRed = true; ctx.recargar(); };
  }
  if (admin) $('#nuevo').onclick = () => formRecorrido(null, ctx, r => abrir(r.id));
  if ($('#rp-ver-rendidas')) $('#rp-ver-rendidas').onclick = () => verRendidas();
  $('#rp-nuevo-pedido').onclick = () => formPedidoReparto(null, ctx, ctx.recargar);
  $('#rp-envio').onclick = () => formEnvio(ctx, s => { guardarSalida(s); hoja(s.id); });
  if ($('#rp-salir-pedidos')) $('#rp-salir-pedidos').onclick = () => formSalirConPedidos(sueltos, ctx, s => { guardarSalida(s); hoja(s.id); });
  $('#rp-salir-vender').onclick = () => formSalirConPedidos(sueltos, ctx, s => { guardarSalida(s); hoja(s.id); }, true);
  $$('[data-ed-pedido]', vista).forEach(b => b.onclick = () => formPedidoReparto(pedidos.find(p => p.id === +b.dataset.edPedido), ctx, ctx.recargar));
  $$('[data-cancelar-pedido]', vista).forEach(b => b.onclick = () => cancelarPedido(pedidos.find(p => p.id === +b.dataset.cancelarPedido), ctx.recargar));
  $$('[data-pdf-pedido]', vista).forEach(b => b.onclick = () => correr(() => pdfNotaPedido(pedidos.find(p => p.id === +b.dataset.pdfPedido), ctx)));
  $$('[data-compartir-pedido]', vista).forEach(b => b.onclick = () => correr(() => pdfNotaPedido(pedidos.find(p => p.id === +b.dataset.compartirPedido), ctx, true)));
  $$('[data-wa-pedido]', vista).forEach(b => b.onclick = () => whatsappPedido(pedidos.find(p => p.id === +b.dataset.waPedido), ctx));
  $$('.rp-tarjeta[data-id]', vista).forEach(el => tarjeta(el, () => abrir(+el.dataset.id)));
  $$('.rp-salida', vista).forEach(el => tarjeta(el, () => hoja(+el.dataset.salida)));
  $$('[data-ir-salida]', vista).forEach(b => b.onclick = () => hoja(+b.dataset.irSalida));
  $$('[data-sumar]', vista).forEach(b => b.onclick = () => formPedidoReparto(null, ctx, ctx.recargar, null, +b.dataset.sumar));
  if ($('#rp-rendir-juntas')) $('#rp-rendir-juntas').onclick = () => {
    if (cola().length) return aviso('Este celular tiene paradas marcadas sin señal: esperá a que se suban (o tocá "Subir ahora")');
    formRendirJuntas(listas, ctx.recargar);
  };
  $$('[data-salir]', vista).forEach(b => b.onclick = () => correr(async () => {
    const s = await llamar('crear_salida', { p: { recorrido_id: +b.dataset.salir } });
    guardarSalida(s); hoja(s.id);
  }));

  function sinSenal() {
    const guardadas = salidasGuardadas();
    vista.innerHTML = `<div class="cabecera"><h2>Reparto</h2><div class="acciones"><button class="btn primario" id="rp-nuevo-pedido">+ Pedido</button></div></div>
      <p class="aviso">Sin señal, y este celular todavía no guardó el reparto: se guarda solo cada vez que la app está abierta con señal.
        ${guardadas.length ? 'Podés seguir con las hojas de ruta abiertas en este celular:' : ''} Los pedidos que anotes quedan en el celular y se suben solos cuando vuelve.</p>
      <div id="rp-cola"></div><div class="rp-lista">${guardadas.map(s => `<div class="rp-tarjeta rp-salida" data-salida="${s.id}"><div class="rp-nombre">${esc(s.recorrido || (s.vehiculo ? 'Venta en la calle' : 'Envío'))}</div>
        <div class="muted">${fechaCorta(s.fecha)}</div></div>`).join('')}</div>`;
    pintarCola($('#rp-cola'));
    $('#rp-nuevo-pedido').onclick = () => formPedidoReparto(null, ctx, () => pintarCola($('#rp-cola')));
    $$('.rp-salida', vista).forEach(el => tarjeta(el, () => hoja(+el.dataset.salida)));
  }

  // Todas las hojas de ruta rendidas, en una lista compacta por período; tocar una la abre
  function verRendidas() {
    const m = modal('Hojas de ruta rendidas', `<div class="fila rp-periodo">${[7, 30, 90].map(d => `<button type="button" class="btn chico" data-dias="${d}">Últimos ${d} días</button>`).join('')}</div>
      <div id="rp-rend-lista" class="tabla-caja"></div>`, { ancho: true });
    const cargar = dias => correr(async () => {
      $$('[data-dias]', m.el).forEach(b => b.classList.toggle('primario', +b.dataset.dias === dias));
      const l = (await llamar('salidas', { p_dias: dias })).salidas.filter(x => x.estado === 'rendida');
      $('#rp-rend-lista', m.el).innerHTML = l.length ? `<table class="tabla"><thead><tr><th>Fecha</th><th>Hoja de ruta</th><th>Repartidor</th><th class="num">Paradas</th><th class="num">Efectivo</th></tr></thead><tbody>
        ${l.map(x => `<tr class="rp-fila-hoja" data-salida="${x.id}" tabindex="0"><td>${fechaCorta(x.fecha)}</td><td>${x.envio ? '🚚 Envío' : esc(x.recorrido || 'Salida')}</td><td>${esc(x.repartidor || '')}</td>
          <td class="num">${x.paradas - x.pendientes} de ${x.paradas}</td><td class="num">${plata(x.efectivo)}</td></tr>`).join('')}</tbody></table>`
        : '<p class="muted">No hay hojas de ruta rendidas en esos días.</p>';
      $$('tr[data-salida]', m.el).forEach(tr => { tr.onclick = () => { m.cerrar(); hoja(+tr.dataset.salida); }; tr.onkeydown = e => { if (e.key === 'Enter') tr.onclick(); }; });
    });
    $$('[data-dias]', m.el).forEach(b => b.onclick = () => cargar(+b.dataset.dias));
    cargar(30);
  }

  // La hoja de ruta, en su propia pantalla ("← Reparto", "atrás" y Esc vuelven)
  function hoja(id) {
    if (!sub) sub = subpantalla(() => { sub = null; ctx.recargar(); });
    hojaDeRuta(vista, ctx, id, () => sub?.cerrar());
  }

  // El recorrido: sus clientes en orden. "← Reparto", "atrás" y Esc vuelven a la lista.
  function abrir(id) {
    if (foto) return aviso('Sin señal: para ver el recorrido hace falta señal');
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
      $('#agregar').onclick = () => elegirCliente(ids, c => guardarOrden([...ids, c.id]), admin);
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

// Elegir un cliente (los que no están en yaEstan). Si no está, "+ Nuevo cliente" lo da de alta ahí mismo (con lo que se buscó
// como nombre, o como teléfono si eran números) y queda elegido.
async function elegirCliente(yaEstan, alElegir, admin = false) {
  let lista;
  try { lista = await pedir('clientes'); escribir(claveClientes(), lista.filter(c => c.activo !== false)); }
  catch (e) { if (e.codigo !== 'red') throw e; lista = leer(claveClientes(), []); }   // sin señal: la última lista que vio este celular
  const todos = lista.filter(c => c.activo !== false && !yaEstan.includes(c.id));
  const m = modal('Elegir cliente', `<div class="fila"><input class="input crece" id="rp-buscar" placeholder="Buscá por nombre, dirección o teléfono" autocomplete="off" autofocus>
      <button type="button" class="btn primario" id="rp-nuevo-cli">+ Nuevo cliente</button></div>
    <div class="rp-elegir" id="rp-res"></div><div class="fila fin"><button type="button" class="btn" data-cerrar>Cancelar</button></div>`);
  const sinAcento = t => String(t ?? '').toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '');
  const pintar = () => {
    const q = sinAcento($('#rp-buscar', m.el).value.trim());
    const ver = todos.filter(c => !q || sinAcento(`${c.nombre} ${c.direccion || ''} ${c.telefono || ''} ${c.documento || ''}`).includes(q)).slice(0, 40);
    $('#rp-res', m.el).innerHTML = ver.length ? ver.map(c => `<button type="button" class="rp-op" data-id="${c.id}"><b>${esc(c.nombre)}</b>
      <span class="muted chico">${esc([c.direccion, c.localidad, c.telefono].filter(Boolean).join(' · '))}</span></button>`).join('')
      : `<p class="muted">${q ? 'No está.' : 'No hay clientes.'} Tocá <b>+ Nuevo cliente</b> para darlo de alta acá mismo.</p>`;
    $$('.rp-op', m.el).forEach(b => b.onclick = () => { m.cerrar(); alElegir(todos.find(c => c.id === +b.dataset.id)); });
  };
  $('#rp-buscar', m.el).oninput = pintar;
  $('#rp-nuevo-cli', m.el).onclick = () => {
    const q = $('#rp-buscar', m.el).value.trim();
    formCliente(null, admin, nuevo => { m.cerrar(); alElegir(nuevo); }, /^\d[\d\s-]{5,}$/.test(q) ? { telefono: q } : { nombre: q });
  };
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

// El repartidor ya pasó por ese cliente: el pedido no se cambia ni se cancela (se corrige en la hoja de ruta)
const marcado = p => p.estado === 'en_salida' && p.parada && p.parada !== 'pendiente';
const PARADA = { entregado: 'entregado · falta rendir', no_estaba: 'no estaba · falta rendir', no_quiso: 'no quiso · falta rendir' };
function estadoPedido(p, texto) {
  if (p.estado !== 'en_salida') return '';
  const t = marcado(p) ? PARADA[p.parada] || 'marcado · falta rendir' : 'en la hoja de ruta';
  return texto ? t : ` <span class="rp-hoy ${marcado(p) ? 'falta' : ''}">${t}</span>`;
}

// ---------- En la ficha del cliente ----------

export async function repartoDelCliente(cont, cliente, ctx, alCambiar) {
  if (!cont || !(ctx.negocio.modulos || []).includes('reparto')) return;
  const [r, peds, sin] = await Promise.all([llamar('reparto_cliente', { p_cliente_id: cliente.id }), llamar('pedidos_reparto', { p_cliente_id: cliente.id }),
    llamar('reparto_sin_rendir', { p_cliente_id: cliente.id })]);
  cont.innerHTML = `<div class="c-titulo"><span aria-hidden="true">🚚</span><h3>Reparto</h3></div>
    <div class="env-cli"><p>${r.recorridos.length ? r.recorridos.map(x => `<b>${esc(x.nombre)}</b> (${esc(textoDias(x.dias))}) · ${x.orden}.º de ${x.de}`).join(' · ')
      : 'No está en ningún recorrido.' + (ctx.yo.rol === 'admin' ? ' Se agrega desde Reparto.' : '')}</p>
      <p>${r.pedido.length ? `Pedido fijo: <b>${esc(textoPedido(r.pedido))}</b>` : '<span class="muted">Sin pedido fijo.</span>'}
        · ${r.lat != null ? `<a href="https://www.google.com/maps/search/?api=1&query=${r.lat},${r.lng}" target="_blank" rel="noopener">📍 Ubicación guardada</a>`
          : '<span class="muted">sin ubicación (el repartidor la guarda desde la hoja de ruta, en la puerta)</span>'}</p>
      ${sin.map(x => `<div class="rp-sin-rendir">⏳ <b>Entregado ${x.envio ? 'en el envío' : 'en el reparto'} del ${fechaCorta(x.fecha)}, falta rendir:</b>
        ${esc(textoPedido(x.items))} (${plata(x.total)})${x.a_cuenta > 0 ? ` · <b>${plata(x.a_cuenta)} a cuenta</b>` : ' · pagado'}.
        <span class="muted chico">Pasa a su cuenta cuando se rinde la hoja de ruta.</span></div>`).join('')}
      ${peds.filter(p => p.parada !== 'entregado').map(p => `<p>📦 Pedido para ${p.primero ? 'el primero que salga' : `${p.fecha ? fechaCorta(p.fecha) : 'el próximo reparto'} (${esc(p.recorrido)})`}: <b>${esc(textoPedido(p.items))}</b>${p.nota ? ` · ${esc(p.nota)}` : ''}
        ${marcado(p) ? ` · <span class="muted">${estadoPedido(p, true)}</span>` : `<button class="link" data-ed-pedido="${p.id}">cambiar</button> · <button class="link" data-cancelar-pedido="${p.id}">cancelar</button>`}</p>`).join('')}
      <div class="fila"><button class="btn" id="rp-pedido">${r.pedido.length ? 'Cambiar pedido fijo' : 'Anotar pedido fijo'}</button>
        <button class="btn" id="rp-pedido-uno">+ Pedido para repartir</button></div></div>`;
  $('#rp-pedido', cont).onclick = () => formPedidoFijo(cliente, r.pedido, alCambiar);
  $('#rp-pedido-uno', cont).onclick = () => formPedidoReparto(null, ctx, alCambiar, { cliente, recorridos: r.recorridos });
  $$('[data-ed-pedido]', cont).forEach(b => b.onclick = () => formPedidoReparto(peds.find(p => p.id === +b.dataset.edPedido), ctx, alCambiar, { cliente, recorridos: r.recorridos }));
  $$('[data-cancelar-pedido]', cont).forEach(b => b.onclick = () => cancelarPedido(peds.find(p => p.id === +b.dataset.cancelarPedido), alCambiar));
}

// ---------- Pedidos ("traeme 3 bidones el jueves"; en un mayorista, el pedido que levanta el preventista) ----------
// Para un recorrido y una fecha (o el próximo reparto), o sin recorrido ("el primero que salga", con o sin fecha). Al salir ese día
// entra solo en la hoja de ruta (y si ya salió, en el momento). El precio queda fijo al anotarlo (el de hoy, con el descuento del
// cliente): lo pone la base; acá se muestra la misma cuenta. Sin señal (un pedido nuevo), queda en el celular y se sube solo.
async function formPedidoReparto(ped, ctx, despues, fijo = null, enSalida = null) {
  const sinSenalAhora = e => e?.codigo === 'red';
  let recorridos, sal;
  try {
    [recorridos, sal] = await Promise.all([pedir('recorridos'), ped ? { salidas: [] } : pedir('salidas')]);
    escribir(claveRecorridos(), recorridos);
  } catch (e) {
    if (!sinSenalAhora(e) || ped) throw e;
    recorridos = leer(claveRecorridos(), []); sal = { salidas: [] };   // sin señal: lo que quedó guardado en el celular
  }
  // las hojas de ruta que están en la calle: el pedido puede entrar ya en una (sumar_pedido_a_salida)
  const calle = sal.salidas.filter(s => s.estado === 'abierta' && s.pendientes > 0 || s.id === enSalida);
  const nombreSalida = s => `${s.envio ? 'Envío' : s.recorrido || 'Salida'}${s.repartidor ? ` de ${s.repartidor}` : ''}${s.envio && s.creado ? ` (${new Date(s.creado).toLocaleTimeString('es-AR', { hour: '2-digit', minute: '2-digit', hourCycle: 'h23' })} hs)` : ''}`;
  let cliente = fijo?.cliente || (ped ? { id: ped.cliente_id, nombre: ped.cliente, descuento: ped.descuento } : null);
  let suyos = fijo?.recorridos || null;
  const clave = ped ? null : crypto.randomUUID();   // el mismo pedido mandado dos veces (sin señal) no se anota dos veces
  // Cada renglón: ref (sin bonificar: el precio del cliente; en lo que ya estaba, el que tenía), base (con la bonificación del
  // renglón: un % o un precio pactado, en bon) y el precio final = base menos la bonificación del pedido (bonif). Lo sin cargo
  // es un renglón aparte del mismo producto, a 0. fijo: lo que ya tenía el pedido conserva su precio.
  const precioHoy = p => r2(+p.precio * (1 - (+cliente?.descuento || 0) / 100));
  let bonif = +ped?.bonif || 0;
  let filas = (ped?.items || []).map(x => { const base = +(x.base ?? x.precio);
    return { producto_id: x.producto_id, nombre: x.nombre, cantidad: +x.cantidad, sin_cargo: !!x.sin_cargo, lista: x.lista ?? null, fijo: true,
      base, ref: x.lista != null ? Math.max(base, r2(+x.lista * (1 - (+ped.descuento || 0) / 100))) : base, bon: null }; });
  const precio = x => x.sin_cargo ? 0 : r2(x.base * (1 - bonif / 100));
  const admin = ctx.yo.rol === 'admin', tope = +(ctx.config?.tope_descuento ?? 10);
  // lo que bonifica por encima del precio del cliente, por producto (contando lo sin cargo): para el tope del empleado
  const bonificado = id => { const xs = filas.filter(x => x.producto_id === id && +x.cantidad > 0), ref = xs.find(x => !x.sin_cargo)?.ref ?? xs[0]?.ref ?? 0;
    const unid = xs.reduce((a, x) => a + +x.cantidad, 0), cobra = xs.reduce((a, x) => a + x.cantidad * precio(x), 0);
    return unid && ref ? Math.max(0, r2((1 - cobra / (unid * ref)) * 100)) : 0; };
  const hayBonif = () => bonif > 0 || filas.some(x => x.sin_cargo || x.bon);
  let editando = null;   // el renglón con "Bonificar" abierto
  const m = modal(ped ? `Cambiar el pedido N.º ${ped.numero}` : 'Nuevo pedido', `<form class="form" id="f-pr">
      <div class="fila"><b class="crece" id="pr-cliente"></b>
        ${fijo || ped ? '' : '<button type="button" class="btn chico" id="pr-elegir">Elegir cliente</button>'}</div>
      <div class="fila"><label class="crece">Lo lleva<select class="input" name="recorrido"></select></label>
        <label class="crece">Para<select class="input" name="cuando"><option value="">El próximo reparto</option><option value="fecha" ${ped?.fecha ? 'selected' : ''}>Un día</option></select></label>
        <label class="pr-fecha" ${ped?.fecha ? '' : 'hidden'}>Fecha<input class="input" type="date" name="fecha" value="${ped?.fecha || ''}"></label></div>
      <p class="muted chico" id="pr-dias"></p>
      <div id="pr-filas"></div>
      <label>Agregar producto<input class="input" id="pr-buscar" placeholder="Buscá por nombre o código" autocomplete="off"></label>
      <div class="rp-elegir" id="pr-res"></div>
      <label class="pr-bonif-pedido">Bonificación de todo el pedido (%) <span class="muted">(opcional, además de lo de cada renglón)</span><input class="input" name="bonif" inputmode="decimal" value="${bonif || ''}" placeholder="Ej.: 5"></label>
      <p class="aviso" id="pr-aviso-bon" hidden></p>
      <label>Nota <span class="muted">(opcional)</span><input class="input" name="nota" maxlength="300" value="${esc(ped?.nota || '')}" placeholder="Dejar en portería"></label>
      <div class="fila fin"><button type="button" class="btn" data-cerrar>Cancelar</button><button class="btn primario">Guardar</button></div></form>`, { ancho: true });
  const f = $('#f-pr', m.el), q = n => $(`[name=${n}]`, f);
  // el aviso: el cliente ya tiene su descuento fijo, y el tope del empleado
  const pintarAvisoBon = () => {
    const el = $('#pr-aviso-bon', m.el), hay = hayBonif();
    el.hidden = !hay || (!+cliente?.descuento && admin);
    el.innerHTML = [+cliente?.descuento ? `⚠️ <b>${esc(cliente.nombre)}</b> ya tiene <b>${cant(cliente.descuento)}% de descuento</b> fijo: la bonificación es además de ese descuento.` : '',
      admin ? '' : `Podés bonificar hasta el <b>${cant(tope)}%</b> sobre el precio del cliente; más que eso, lo tiene que dar el dueño.`].filter(Boolean).join(' ');
  };
  q('bonif').oninput = () => { const v = numero(q('bonif').value) || 0; bonif = v > 0 && v < 100 ? v : 0; pintarFilas(); };
  const pintarCliente = () => {
    $('#pr-cliente', m.el).innerHTML = cliente ? `${esc(cliente.nombre)}${+cliente.descuento ? ` <span class="ok chico">−${cant(cliente.descuento)}%</span>` : ''}` : '<span class="muted">Sin cliente</span>';
  };
  const pintarRec = () => {
    const ids = (suyos || []).map(x => x.id);
    const orden = [...recorridos.filter(r => ids.includes(r.id)), ...recorridos.filter(r => !ids.includes(r.id))];
    // sin recorridos (un mayorista que reparte por pedido): "el primero que salga", con o sin fecha
    const elegido = enSalida ? 's' + enSalida : ped ? (ped.primero ? 'primero' : ped.recorrido_id) : (ids.length === 1 ? ids[0] : !recorridos.length ? 'primero' : null);
    q('recorrido').innerHTML = `${elegido ? '' : '<option value="">Elegí el recorrido</option>'}${calle.length ? `<optgroup label="🛵 En la calle ahora: entra ya en su hoja de ruta">${calle.map(s => `<option value="s${s.id}" ${'s' + s.id === elegido ? 'selected' : ''}>🛵 ${esc(nombreSalida(s))}</option>`).join('')}</optgroup><optgroup label="Para después">` : ''}<option value="primero" ${elegido === 'primero' ? 'selected' : ''}>🚀 ${recorridos.length ? 'El primero que salga (cualquier recorrido o un envío rápido)' : 'La próxima salida (o un envío)'}</option>${orden.map(r => `<option value="${r.id}" ${r.id === elegido ? 'selected' : ''}>${esc(r.nombre)} (${esc(textoDias(r.dias))})${ids.includes(r.id) ? ' ★' : ''}</option>`).join('')}${calle.length ? '</optgroup>' : ''}`;
    pintarDias();
  };
  const pintarDias = () => {
    const v = q('recorrido').value, primero = v === 'primero', ya = v.startsWith('s'), r = recorridos.find(x => x.id === +v);
    q('cuando').closest('label').hidden = ya; if (ya) { q('cuando').value = ''; $('.pr-fecha', m.el).hidden = true; }
    q('cuando').options[0].textContent = primero ? 'Cuanto antes' : 'El próximo reparto';
    $('#pr-dias', m.el).textContent = ya ? 'Entra ya en esa hoja de ruta: al repartidor le aparece con un aviso. Si no llega a entregarlo, queda para el primero que salga.'
      : primero ? (q('cuando').value === 'fecha' ? 'Lo lleva la salida de ese día (de cualquier recorrido) o un envío que lo elija.' : 'Lo lleva la próxima salida que se arme (de cualquier recorrido), o un envío rápido si lo elegís.')
      : r ? `${r.nombre} sale: ${textoDias(r.dias)}.` : '';
  };
  const total = () => r2(filas.reduce((a, x) => a + (+x.cantidad || 0) * precio(x), 0));
  const sinBonif = () => r2(filas.reduce((a, x) => a + (+x.cantidad || 0) * (x.sin_cargo ? (filas.find(y => y.producto_id === x.producto_id && !y.sin_cargo)?.ref ?? x.ref ?? 0) : x.ref), 0));
  const pintarTotal = () => { const t = $('#pr-total', m.el); if (t) t.textContent = plata(total());
    const b = $('#pr-bonificado', m.el); if (b) { const d = r2(sinBonif() - total()); b.textContent = d > 0.004 ? `Bonificado: ${plata(d)}` : ''; }
    pintarAvisoBon(); };
  // Bonificar un renglón: un % sobre el precio del cliente, un precio pactado o unidades sin cargo (un renglón aparte, a 0)
  const editorBon = k => { const x = filas[k], gratis = filas.find(y => y.producto_id === x.producto_id && y.sin_cargo);
    return `<tr class="pr-bon"><td colspan="2"><div class="fila">
      <label class="crece">Bonificación<select class="input" data-bon-tipo>
        <option value="">Sin bonificación</option><option value="pct" ${x.bon?.tipo === 'pct' ? 'selected' : ''}>% de descuento</option>
        <option value="precio" ${x.bon?.tipo === 'precio' ? 'selected' : ''}>Precio pactado (c/u)</option></select></label>
      <label class="crece" data-bon-v-l ${x.bon ? '' : 'hidden'}>${x.bon?.tipo === 'precio' ? 'Precio' : '%'}<input class="input" data-bon-v inputmode="decimal" value="${x.bon?.v ?? ''}"></label>
      <label class="crece">Unidades sin cargo<input class="input" data-bon-gratis inputmode="decimal" value="${gratis ? gratis.cantidad : ''}" placeholder="Ej.: 1 (12 + 1)"></label></div>
      <p class="muted chico">Precio del cliente: ${plata(x.ref)} c/u${+cliente?.descuento ? ` (ya con su ${cant(cliente.descuento)}%)` : ''}.</p>
      <div class="fila fin"><button type="button" class="btn chico" data-bon-cerrar>Cancelar</button><button type="button" class="btn primario chico" data-bon-ok>Aplicar</button></div></td></tr>`; };
  const pintarFilas = () => {
    $('#pr-filas', m.el).innerHTML = filas.length ? `<table class="tabla pr-tabla"><tbody>${filas.map((x, k) => { const b = cat.producto(x.producto_id)?.bulto, pu = precio(x);
      const menos = !x.sin_cargo && x.ref > 0 && pu < x.ref - 0.004 ? r2((1 - pu / x.ref) * 100) : 0;
      return `<tr class="${x.sin_cargo ? 'pr-gratis' : ''}"><td>${esc(x.nombre)}${x.sin_cargo ? ' <span class="ok chico">🎁 sin cargo</span>' : ''}
        <div class="muted chico">${x.sin_cargo ? '' : `${plata(pu)} c/u${menos ? ` <span class="ok">(−${cant(menos)}%)</span>` : ''} · <button type="button" class="link chico" data-bonificar="${k}">🏷️ Bonificar</button>`}${b ? `${x.sin_cargo ? '' : ' · '}<button type="button" class="link chico" data-bulto="${k}">${textoBotonBulto(x.cantidad, b)}</button>` : ''}<span data-en-bultos="${k}">${enBultos(x.cantidad, b) ? ` · ${enBultos(x.cantidad, b)}` : ''}</span></div></td>
        <td class="num nowrap"><input class="input pf-cant" data-k="${k}" inputmode="decimal" value="${x.cantidad}"> <button type="button" class="btn chico peligro" data-quitar="${k}" title="Sacar">✕</button>
          <div class="chico" data-imp="${k}">${plata(x.cantidad * pu)}</div></td></tr>${editando === k ? editorBon(k) : ''}`; }).join('')}</tbody>
        <tfoot><tr><td><b>Total</b>${+cliente?.descuento ? ` <span class="muted chico">(con el ${cant(cliente.descuento)}% del cliente${bonif ? ` y ${cant(bonif)}% del pedido` : ''})</span>` : bonif ? ` <span class="muted chico">(con el ${cant(bonif)}% del pedido)</span>` : ''}
          <div class="ok chico" id="pr-bonificado"></div></td><td class="num"><b id="pr-total"></b></td></tr></tfoot></table>`
      : '<p class="muted">Agregá lo que pidió.</p>';
    $$('.pf-cant[data-k]', m.el).forEach(i => {
      i.oninput = () => { const k = +i.dataset.k, x = filas[k], b = cat.producto(x.producto_id)?.bulto; x.cantidad = numero(i.value) || 0;
        $(`[data-imp="${k}"]`, m.el).textContent = plata(x.cantidad * precio(x));
        $(`[data-en-bultos="${k}"]`, m.el).textContent = enBultos(x.cantidad, b) ? ` · ${enBultos(x.cantidad, b)}` : ''; pintarTotal(); };
      // 2b = 2 bultos, 2b+3 (al salir del campo, para no cambiar lo que se está escribiendo)
      i.onchange = () => { const x = filas[+i.dataset.k], b = cat.producto(x.producto_id)?.bulto; if (b && /b/i.test(i.value)) { x.cantidad = cantidadConBultos(i.value, b) || 0; pintarFilas(); } };
    });
    $$('[data-bulto]', m.el).forEach(b => b.onclick = () => { const x = filas[+b.dataset.bulto], bu = +cat.producto(x.producto_id)?.bulto; if (bu) x.cantidad = sumarBulto(x.cantidad, bu); pintarFilas(); });
    $$('[data-quitar]', m.el).forEach(b => b.onclick = () => { filas.splice(+b.dataset.quitar, 1); editando = null; pintarFilas(); });
    $$('[data-bonificar]', m.el).forEach(b => b.onclick = () => { editando = editando === +b.dataset.bonificar ? null : +b.dataset.bonificar; pintarFilas(); });
    const ed = $('.pr-bon', m.el);
    if (ed) {
      const x = filas[editando], tipo = $('[data-bon-tipo]', ed), v = $('[data-bon-v]', ed);
      tipo.onchange = () => { $('[data-bon-v-l]', ed).hidden = !tipo.value; $('[data-bon-v-l]', ed).firstChild.textContent = tipo.value === 'precio' ? 'Precio' : '%'; v.value = ''; v.focus(); };
      $('[data-bon-cerrar]', ed).onclick = () => { editando = null; pintarFilas(); };
      $('[data-bon-ok]', ed).onclick = () => {
        const n = numero(v.value), g = numero($('[data-bon-gratis]', ed).value) || 0;
        if (tipo.value === 'pct' && !(n > 0 && n < 100)) return aviso('Poné el % de descuento (entre 0 y 100)');
        if (tipo.value === 'precio' && !(n >= 0)) return aviso('Poné el precio pactado');
        if (g < 0) return aviso('Las unidades sin cargo no pueden ser negativas');
        x.bon = tipo.value ? { tipo: tipo.value, v: n } : null;
        x.base = tipo.value === 'pct' ? r2(x.ref * (1 - n / 100)) : tipo.value === 'precio' ? r2(n) : x.ref;
        const k = filas.findIndex(y => y.producto_id === x.producto_id && y.sin_cargo);
        if (g > 0 && k >= 0) filas[k].cantidad = g;
        else if (g > 0) filas.splice(editando + 1, 0, { producto_id: x.producto_id, nombre: x.nombre, cantidad: g, sin_cargo: true, lista: x.lista, ref: x.ref, base: 0, bon: null });
        else if (k >= 0) filas.splice(k, 1);
        editando = null; pintarFilas();
      };
    }
    pintarTotal();
  };
  q('recorrido').onchange = pintarDias;
  q('cuando').onchange = () => { $('.pr-fecha', m.el).hidden = q('cuando').value !== 'fecha'; pintarDias(); };
  if ($('#pr-elegir', m.el)) $('#pr-elegir', m.el).onclick = () => elegirCliente([], async c => {
    cliente = c; pintarCliente();
    filas.forEach(x => { if (x.fijo) return; x.ref = precioHoy(cat.producto(x.producto_id) || x);   // con el descuento de este cliente
      x.base = x.bon?.tipo === 'pct' ? r2(x.ref * (1 - x.bon.v / 100)) : x.bon?.tipo === 'precio' ? x.bon.v : x.ref; });
    pintarFilas();
    try { suyos = (await pedir('reparto_cliente', { p_cliente_id: c.id })).recorridos; } catch { suyos = []; }
    pintarRec();
  }, ctx.yo.rol === 'admin');
  $('#pr-buscar', m.el).oninput = () => {
    const t = $('#pr-buscar', m.el).value.trim();
    const res = t ? (cat.porCodigoDeBarras(t) ? [cat.porCodigoDeBarras(t)] : cat.buscar(t, 6)) : [];
    $('#pr-res', m.el).innerHTML = res.map(p => `<button type="button" class="rp-op" data-id="${p.id}"><b>${esc(p.nombre)}</b>
      <span class="muted chico">${plata(precioHoy(p))}${+p.bulto >= 2 ? ` · bulto de ${p.bulto}` : ''} · stock ${cant(p.stock)}</span></button>`).join('');
    $$('#pr-res .rp-op', m.el).forEach(b => b.onclick = () => {
      const p = cat.producto(+b.dataset.id), ya = filas.find(x => x.producto_id === p.id && !x.sin_cargo);
      if (ya) ya.cantidad += 1; else filas.push({ producto_id: p.id, nombre: p.nombre, cantidad: 1, ref: precioHoy(p), base: precioHoy(p), lista: +p.precio, bon: null });
      $('#pr-buscar', m.el).value = ''; $('#pr-res', m.el).innerHTML = ''; pintarFilas();
    });
  };
  f.onsubmit = ev => {
    ev.preventDefault();
    if (!cliente) return aviso('Elegí el cliente');
    if (!q('recorrido').value) return aviso('Elegí el recorrido');
    if (q('cuando').value === 'fecha' && !q('fecha').value) return aviso('Elegí la fecha');
    const items = filas.filter(x => +x.cantidad > 0);
    if (!items.length) return aviso('Agregá lo que pidió');
    if (!admin) for (const id of new Set(items.map(x => x.producto_id))) {
      const pct = bonificado(id);
      if (pct > tope + 0.05) return aviso(`La bonificación de "${items.find(x => x.producto_id === id).nombre}" es del ${cant(pct)}% y tu tope es ${cant(tope)}%: la tiene que dar el dueño`);
    }
    const renglones = items.map(x => x.sin_cargo ? { producto_id: x.producto_id, cantidad: x.cantidad, sin_cargo: true }
      : { producto_id: x.producto_id, cantidad: x.cantidad, precio: precio(x), ...(bonif ? { base: x.base } : {}) });
    correr(async () => {
      if (q('recorrido').value.startsWith('s')) {
        const s = calle.find(x => 's' + x.id === q('recorrido').value);
        await llamar('sumar_pedido_a_salida', { p_salida_id: s.id, p: { cliente_id: cliente.id, items: renglones, nota: q('nota').value, bonif: bonif || null } });
        m.cerrar(); aviso(`Pedido sumado a la hoja de ruta: ${nombreSalida(s)}`, 'ok'); return despues();
      }
      const primero = q('recorrido').value === 'primero';
      const datos = { id: ped?.id, clave, cliente_id: cliente.id, recorrido_id: primero ? null : +q('recorrido').value, primero,
        fecha: q('cuando').value === 'fecha' ? q('fecha').value : null, items: renglones, nota: q('nota').value, bonif: bonif || null };
      let r;
      try { r = await llamar('guardar_pedido_reparto', { p: datos }); }
      catch (e) {
        if (!sinSenalAhora(e) || ped) throw e;
        // sin señal: queda en el celular y se sube solo cuando vuelve (con su clave: no se anota dos veces)
        encolarPedido({ clave, datos, cliente: cliente.nombre, total: total(), cuando: new Date().toISOString() });
        m.cerrar(); aviso('Sin señal: el pedido quedó guardado en el celular y se sube solo cuando vuelva', 'info'); return despues();
      }
      m.cerrar(); despues();
      pedidoAnotado(r, ctx, !!ped);
    });
  };
  pintarCliente(); pintarRec(); pintarFilas();
}

// Recién anotado: la nota de pedido (PDF) y mandarla por WhatsApp al cliente
function pedidoAnotado(p, ctx, cambio) {
  const compartible = sePuedeCompartir();
  if (compartible) precargarPdf();
  const m = modal(`Pedido N.º ${p.numero} ${cambio ? 'cambiado' : 'anotado'}`, `<p><b>${esc(p.cliente)}</b> · ${esc(textoPedido(p.items))}</p>
    <p>Total: <b>${plata(p.total)}</b> · ${esc(textoEntrega(p))}</p>
    <div class="fila fin"><button class="btn" id="pa-pdf">📄 Nota de pedido</button>${compartible ? '<button class="btn" id="pa-compartir" title="El menú de compartir del celular, con la nota de pedido en PDF: elegí WhatsApp y el cliente">📤 Compartir</button>' : ''}
      ${p.telefono ? '<button class="btn" id="pa-wa">💬 Mandar por WhatsApp</button>' : ''}<button class="btn primario" data-cerrar>Listo</button></div>`);
  $('#pa-pdf', m.el).onclick = () => correr(() => pdfNotaPedido(p, ctx));
  if (compartible) $('#pa-compartir', m.el).onclick = () => correr(() => pdfNotaPedido(p, ctx, true));
  if (p.telefono) $('#pa-wa', m.el).onclick = () => whatsappPedido(p, ctx);
}

// Cuándo se entrega, en palabras
const textoEntrega = p => `Entrega: ${p.fecha ? fechaCorta(p.fecha) : p.primero ? 'cuanto antes' : 'el próximo reparto'}${p.primero ? '' : ` (${p.recorrido})`}`;

// El pedido por WhatsApp al cliente: renglones, total, entrega y nota
function whatsappPedido(p, ctx) {
  const renglon = x => `• ${enBultos(x.cantidad, x.bulto) ? `${enBultos(x.cantidad, x.bulto)} (${cant(x.cantidad)} u.)` : cant(x.cantidad)} ${x.nombre} — ${x.sin_cargo ? 'sin cargo' : plata(x.cantidad * x.precio)}`;
  const texto = [`*Pedido N.º ${p.numero}* — ${ctx.negocio.nombre}`, `Cliente: ${p.cliente}`, '', ...p.items.map(renglon), '',
    `*Total: ${plata(p.total)}*${+p.descuento || +p.bonif ? ` (con ${[+p.descuento && `el ${cant(p.descuento)}% de descuento`, +p.bonif && `${cant(p.bonif)}% de bonificación`].filter(Boolean).join(' y ')})` : ''}`, textoEntrega(p), p.nota ? `Nota: ${p.nota}` : ''].filter((x, i, a) => x !== '' || a[i - 1] !== '').join('\n').trim();
  window.open(`https://wa.me/${telefonoWhatsApp(p.telefono)}?text=${encodeURIComponent(texto)}`, '_blank', 'noopener');
}

// ---------- Envío rápido ----------
// Una hoja de ruta sin recorrido para salir ya (una garrafa): repartidor, el cliente y lo que lleva, y los pedidos pendientes que
// se quieran sumar (los del cliente vienen tildados; los "para el primero que salga" se sugieren). Después es una salida como cualquiera.
async function formEnvio(ctx, alCrear) {
  const pend = (await llamar('pedidos_reparto')).filter(p => p.estado === 'pendiente');
  let cliente = null;
  const filas = [];
  const m = modal('🚚 Envío rápido', `<form class="form" id="f-env-r">
      <div class="fila"><label class="crece">Repartidor<select class="input" name="repartidor">${(ctx.usuarios || []).map(u => `<option value="${u.id}" ${u.id === ctx.yo.id ? 'selected' : ''}>${esc(u.nombre)}</option>`).join('')}</select></label></div>
      <div class="fila"><b class="crece" id="er-cliente"><span class="muted">¿A quién?</span></b><button type="button" class="btn chico" id="er-elegir">Elegir cliente</button></div>
      <div id="er-filas"></div>
      <label>Qué lleva<input class="input" id="er-buscar" placeholder="Buscá por nombre o código (una garrafa, un bidón…)" autocomplete="off"></label>
      <div class="rp-elegir" id="er-res"></div>
      <label>Nota <span class="muted">(opcional)</span><input class="input" name="nota" maxlength="300" placeholder="Urgente, tocar timbre 2"></label>
      <div id="er-pend"></div>
      <div class="fila fin"><button type="button" class="btn" data-cerrar>Cancelar</button><button class="btn primario">Salir con el envío</button></div></form>`, { ancho: true });
  const f = $('#f-env-r', m.el);
  const marcados = new Set();
  const pintarPend = () => {
    const del = cliente ? pend.filter(p => p.cliente_id === cliente.id) : [];
    const primeros = pend.filter(p => p.primero && !del.includes(p));
    const fila = p => `<label class="check"><input type="checkbox" data-ped="${p.id}" ${marcados.has(p.id) ? 'checked' : ''}> <b>${esc(p.cliente)}</b>: ${esc(textoPedido(p.items))}${p.nota ? ` <span class="muted">· ${esc(p.nota)}</span>` : ''}</label>`;
    $('#er-pend', m.el).innerHTML = (del.length ? `<h3>Pedidos pendientes de ${esc(cliente.nombre)}</h3>${del.map(fila).join('')}` : '')
      + (primeros.length ? `<h3>¿Llevás también lo pendiente "para el primero que salga"?</h3>${primeros.map(fila).join('')}` : '');
    $$('[data-ped]', m.el).forEach(i => i.onchange = () => { if (i.checked) marcados.add(+i.dataset.ped); else marcados.delete(+i.dataset.ped); });
  };
  const pintarFilas = () => {
    $('#er-filas', m.el).innerHTML = filas.length ? `<table class="tabla"><tbody>${filas.map((x, k) => `<tr><td>${esc(x.nombre)}</td>
      <td class="num nowrap"><input class="input pf-cant" data-k="${k}" inputmode="decimal" value="${x.cantidad}"> <button type="button" class="btn chico peligro" data-quitar="${k}">✕</button></td></tr>`).join('')}</tbody></table>` : '';
    $$('.pf-cant[data-k]', m.el).forEach(i => i.oninput = () => { filas[+i.dataset.k].cantidad = numero(i.value); });
    $$('[data-quitar]', m.el).forEach(b => b.onclick = () => { filas.splice(+b.dataset.quitar, 1); pintarFilas(); });
  };
  $('#er-elegir', m.el).onclick = () => elegirCliente([], c => {
    cliente = c; $('#er-cliente', m.el).textContent = c.nombre;
    for (const p of pend) if (p.cliente_id === c.id) marcados.add(p.id);   // lo pendiente del cliente, tildado
    pintarPend();
  }, ctx.yo.rol === 'admin');
  $('#er-buscar', m.el).oninput = () => {
    const t = $('#er-buscar', m.el).value.trim();
    const res = t ? (cat.porCodigoDeBarras(t) ? [cat.porCodigoDeBarras(t)] : cat.buscar(t, 6)) : [];
    $('#er-res', m.el).innerHTML = res.map(p => `<button type="button" class="rp-op" data-id="${p.id}"><b>${esc(p.nombre)}</b></button>`).join('');
    $$('#er-res .rp-op', m.el).forEach(b => b.onclick = () => {
      const p = cat.producto(+b.dataset.id), ya = filas.find(x => x.producto_id === p.id);
      if (ya) ya.cantidad += 1; else filas.push({ producto_id: p.id, nombre: p.nombre, cantidad: 1 });
      $('#er-buscar', m.el).value = ''; $('#er-res', m.el).innerHTML = ''; pintarFilas();
    });
  };
  f.onsubmit = ev => {
    ev.preventDefault();
    const items = filas.filter(x => +x.cantidad > 0);
    if (items.length && !cliente) return aviso('Elegí a quién se lo llevás');
    if (!cliente && !marcados.size) return aviso('Elegí a quién se lo llevás, o tildá algún pedido pendiente');
    correr(async () => {
      const s = await llamar('crear_envio', { p: { repartidor_id: +f.repartidor.value, cliente_id: cliente?.id ?? null, nota: f.nota.value,
        items: items.map(x => ({ producto_id: x.producto_id, cantidad: x.cantidad })), pedidos: [...marcados] } });
      m.cerrar(); aviso('Envío listo: ya está su hoja de ruta', 'ok'); alCrear(s);
    });
  };
  pintarPend();
}

async function cancelarPedido(p, despues) {
  if (!await confirmar('Cancelar pedido', `¿Cancelar el pedido${p.numero ? ` N.º ${p.numero}` : ''} de ${p.cliente} (${textoPedido(p.items)})?`, 'Cancelar pedido')) return;
  correr(async () => { await llamar('cancelar_pedido_reparto', { p_id: p.id }); aviso('Pedido cancelado', 'ok'); despues(); });
}

// ---------- Hoja de ruta (el celular del repartidor) ----------
// La salida se guarda en el celular cada vez que se abre: sin señal se sigue con esa copia. Cada parada marcada va a una cola
// (en el celular) y se sube en cuanto hay señal; marcar_parada deja la parada como se manda, así que reintentar no duplica nada.

const fechaCorta = f => f ? new Date(f + 'T12:00').toLocaleDateString('es-AR', { weekday: 'short', day: '2-digit', month: '2-digit' }) : '';
const r2 = n => Math.round((+n || 0) * 100) / 100;
let negocio = null;
const claveSalida = id => `kioscos.reparto.salida.${negocio}.${id}`;
const claveCola = () => `kioscos.reparto.cola.${negocio}`;
const clavePedidos = () => `kioscos.reparto.pedidos.${negocio}`;      // pedidos anotados sin señal
const claveVentas = () => `kioscos.reparto.ventas.${negocio}`;        // ventas en la calle hechas sin señal
const claveClientes = () => `kioscos.reparto.clientes.${negocio}`;    // para elegir el cliente sin señal
const claveRecorridos = () => `kioscos.reparto.recorridos.${negocio}`;
const claveFoto = () => `kioscos.reparto.foto.${negocio}`;              // la pantalla de Reparto, para verla sin señal
const claveRechazos = () => `kioscos.reparto.rechazos.${negocio}`;      // lo que la base no aceptó al subirlo (para revisarlo)
const leer = (k, def) => { try { return JSON.parse(localStorage.getItem(k) || 'null') ?? def; } catch { return def; } };
const escribir = (k, v) => { try { if (v == null) localStorage.removeItem(k); else localStorage.setItem(k, JSON.stringify(v)); } catch { /* sin lugar */ } };

function guardarSalida(s) {
  if (!negocio) return;
  if (s.estado === 'abierta') escribir(claveSalida(s.id), s); else escribir(claveSalida(s.id), null);
}
function salidasGuardadas() {
  const r = [];
  try { for (let i = 0; i < localStorage.length; i++) { const k = localStorage.key(i); if (k.startsWith(`kioscos.reparto.salida.${negocio}.`)) { const s = leer(k, null); if (s) r.push(s); } } } catch { /* nada */ }
  return r;
}

const cola = () => leer(claveCola(), []);
const colaPedidos = () => leer(clavePedidos(), []);
function encolarPedido(x) { escribir(clavePedidos(), [...colaPedidos().filter(y => y.clave !== x.clave), x]); pintarCola($('#rp-cola')); }
const colaVentas = () => leer(claveVentas(), []);
function encolarVenta(x) { escribir(claveVentas(), [...colaVentas().filter(y => y.clave !== x.clave), x]); return subirCola(); }
// lo vendido en la calle que todavía no subió, encima de lo que vino de la base
function ventasEnCola(s) {
  if (!s.vehiculo) return s;
  const ya = new Set(s.vehiculo.ventas.map(v => v.clave));
  for (const x of colaVentas()) if (x.salida === s.id && !ya.has(x.clave)) s.vehiculo.ventas.push({ ...x.venta, pendiente: true });
  return s;
}
// lo que se marcó y se vendió en este celular y todavía no subió, encima de una hoja de ruta (la de la base o la guardada)
function conLoLocal(s) {
  ventasEnCola(s);
  const enCola = new Map(cola().map(x => [x.parada, x.datos]));
  for (const pa of s.paradas) if (enCola.has(pa.id)) aplicar(pa, enCola.get(pa.id));
  return s;
}
const tieneCola = s => cola().some(x => s.paradas.some(p => p.id === x.parada)) || colaVentas().some(x => x.salida === s.id);

// ---------- Sin señal ----------
// El celular sabe que no tiene señal (modo avión) o un pedido a la base ya falló por la conexión (sinconexion.js prueba cada
// 20 s si volvió): no se espera a la base, se usa lo guardado.
let forzarRed = false;   // "Reintentar": probar la base aunque parezca que no hay señal
const sinSenalYa = () => sinRed() || sc.estaSinConexion();
const pedir = (f, args) => sinSenalYa() ? Promise.reject(new ErrorBase('Sin conexión a internet', 'red')) : llamar(f, args);

// Con señal, todo lo que el repartidor necesita queda guardado en el celular: la pantalla de Reparto (recorridos, hojas de
// ruta, pedidos), cada hoja de ruta abierta completa (paradas, carga del vehículo, ventas en la calle), los clientes (con su
// descuento) y los envases. Se hace al entrar con señal (app.js) y cada 5 minutos con la app abierta, y al abrir Reparto.
let fotoCada = null, fotoClientes = 0, sacando = null;
export function prepararReparto(ctx) {
  if (!(ctx.negocio.modulos || []).includes('reparto')) return;
  iniciarCola(ctx);
  clearInterval(fotoCada);
  fotoCada = setInterval(() => sacarFoto(ctx).catch(() => {}), 5 * 60 * 1000);
  sacarFoto(ctx).catch(() => {});
}
function sacarFoto(ctx, ya) {
  if (sacando || sinSenalYa()) return sacando || Promise.resolve();
  sacando = (async () => {
    const [lista, sal, pedidos] = ya || await Promise.all([llamar('recorridos'), llamar('salidas'), llamar('pedidos_reparto')]);
    escribir(claveFoto(), { cuando: new Date().toISOString(), lista, sal, pedidos });
    escribir(claveRecorridos(), lista);
    const abiertas = sal.salidas.filter(x => x.estado === 'abierta').slice(0, 30), ids = new Set(abiertas.map(x => x.id));
    // las guardadas que ya no están abiertas (se rindieron o anularon en otro aparato), si no tienen nada sin subir
    for (const g of salidasGuardadas()) if (!ids.has(g.id) && !tieneCola(g)) escribir(claveSalida(g.id), null);
    for (const x of abiertas) guardarSalida(await llamar('salida', { p_id: x.id }));
    if (Date.now() - fotoClientes > 30 * 60 * 1000) {   // la lista de clientes es más pesada: cada media hora
      escribir(claveClientes(), (await llamar('clientes')).filter(c => c.activo !== false));
      fotoClientes = Date.now();
    }
    await cargarParaVender(ctx);
  })().catch(e => { if (e?.codigo === 'red') sc.marcarSinConexion(); }).finally(() => { sacando = null; });
  return sacando;
}
// La foto con lo hecho en este celular encima: cada hoja de ruta abierta con sus paradas marcadas y ventas sin subir, y las
// hojas que se abrieron en este celular después de la foto.
function fotoConLoLocal() {
  const f = leer(claveFoto(), null);
  if (!f?.sal) return null;
  const guardadas = new Map(salidasGuardadas().map(g => [g.id, conLoLocal(g)]));
  const resumen = (x, g) => {
    const ventas = (g.vehiculo?.ventas || []).filter(v => !v.anulada);
    const ent = [...g.paradas.filter(p => p.estado === 'entregado'), ...ventas];
    return { ...x, paradas: g.paradas.length, pendientes: g.paradas.filter(p => p.estado === 'pendiente').length, ventas_calle: ventas.length,
      efectivo: r2(ent.reduce((a, p) => a + +p.efectivo, 0)) };
  };
  const salidas = f.sal.salidas.map(x => guardadas.has(x.id) ? resumen(x, guardadas.get(x.id)) : x);
  for (const g of guardadas.values()) if (!salidas.some(x => x.id === g.id)) salidas.unshift(resumen({ id: g.id, fecha: g.fecha, estado: 'abierta',
    recorrido: g.recorrido, repartidor: g.repartidor, envio: !g.recorrido, con_carga: !!g.vehiculo, creado: g.creado }, g));
  return { ...f, sal: { ...f.sal, salidas } };
}
function avisoFoto(cuando) {
  const d = new Date(cuando), hoy = d.toDateString() === new Date().toDateString();
  const hora = d.toLocaleTimeString('es-AR', { hour: '2-digit', minute: '2-digit', hourCycle: 'h23' });
  return `<p class="aviso rp-sin-senal">📶 <b>Sin señal.</b> Lo que ves es de ${hoy ? 'hoy' : d.toLocaleDateString('es-AR')} a las ${hora} (la última vez que hubo señal).
    Podés vender en la calle, marcar paradas y anotar pedidos: se suben solos cuando vuelve. Lo demás necesita señal.
    <button class="btn chico" id="rp-reintentar">Reintentar</button></p>`;
}

let subiendo = false, alSubir = null, refresco = null;
function iniciarCola(ctx) {
  if (negocio === ctx.negocio.id) return;
  negocio = ctx.negocio.id;
  window.addEventListener('online', () => subirCola());
  setInterval(() => { if (cola().length || colaPedidos().length || colaVentas().length) subirCola(); }, 30000);
  subirCola();
}
function encolar(paradaId, datos, cliente) {
  escribir(claveCola(), [...cola().filter(x => x.parada !== paradaId), { parada: paradaId, datos, cliente, cuando: new Date().toISOString() }]);
  return subirCola();
}
// Lo que la base no aceptó (por ejemplo, la hoja de ruta ya se rindió desde otro aparato): no se pierde, queda en el celular
// para que alguien lo vea y lo anote a mano (Reparto → "Ver").
const rechazos = () => leer(claveRechazos(), []);
function rechazar(que, error, datos) {
  escribir(claveRechazos(), [...rechazos(), { que, error, datos, cuando: new Date().toISOString() }]);
  aviso(`No se pudo subir ${que}: ${error}`);
}
// Errores que no son un "no" de la base a lo que se manda: queda en la cola y se vuelve a probar. Sin señal, el usuario con PIN
// vencido (volver a entrar) o el pedido llegó sin la sesión de la cuenta (por ejemplo, recién vuelta la señal).
let avisoCuenta = 0;
function paraDespues(e) {
  if (e.sinCuenta && Date.now() - avisoCuenta > 5 * 60 * 1000) {
    avisoCuenta = Date.now();
    aviso('No se pudo subir lo hecho sin señal: la conexión con la base no está lista. Se vuelve a probar sola; si sigue, recargá la página con ↻');
  }
  return e.codigo === 'red' || e.codigo === 'sesion' || !!e.sinCuenta;
}
// "Volver a intentar" desde la lista de lo que no se pudo subir: vuelve a su cola
function reintentarRechazo(x) {
  const d = x.datos;
  if (d.parada) escribir(claveCola(), [...cola().filter(y => y.parada !== d.parada), d]);
  else if (d.venta) escribir(claveVentas(), [...colaVentas().filter(y => y.clave !== d.clave), d]);
  else escribir(clavePedidos(), [...colaPedidos().filter(y => y.clave !== d.clave), d]);
  escribir(claveRechazos(), rechazos().filter(y => y.cuando !== x.cuando || y.que !== x.que));
  return subirCola();
}
async function subirCola() {
  if (subiendo) return;
  subiendo = true;
  try {
    for (const x of cola()) {
      try { await llamar('marcar_parada', { p_id: x.parada, p: x.datos }); }
      catch (e) {
        if (paraDespues(e)) break;   // sin señal (o hay que volver a entrar): queda para después
        rechazar(`la parada de ${x.cliente || 'un cliente'} (${ESTADO[x.datos.estado]?.[1] || x.datos.estado})`, e.message, x);
      }
      escribir(claveCola(), cola().filter(y => !(y.parada === x.parada && y.cuando === x.cuando)));
    }
    for (const x of colaPedidos()) {   // los pedidos anotados sin señal (con su clave: reintentar no los duplica)
      try { const r = await llamar('guardar_pedido_reparto', { p: x.datos }); aviso(`Se subió el pedido de ${x.cliente}: N.º ${r.numero}`, 'ok'); }
      catch (e) {
        if (paraDespues(e)) break;
        rechazar(`el pedido de ${x.cliente} (${plata(x.total)})`, e.message, x);
      }
      escribir(clavePedidos(), colaPedidos().filter(y => y.clave !== x.clave));
    }
    for (const x of colaVentas()) {   // las ventas en la calle (con su clave: reintentar no las duplica)
      try { guardarSalida(ventasEnCola(await llamar('vender_en_calle', { p_salida_id: x.salida, p: x.datos }))); }
      catch (e) {
        if (paraDespues(e)) break;
        rechazar(`la venta en la calle a ${x.venta.cliente || 'consumidor final'} (${plata(x.venta.importe)}, ${new Date(x.venta.creado).toLocaleTimeString('es-AR', { hour: '2-digit', minute: '2-digit', hourCycle: 'h23' })} hs)`, e.message, x);
      }
      escribir(claveVentas(), colaVentas().filter(y => y.clave !== x.clave));
    }
  } finally { subiendo = false; pintarCola($('#rp-cola')); alSubir?.(); }
}
function pintarCola(el) {
  if (!el) return;
  const n = cola().length, ps = colaPedidos(), vs = colaVentas().length;
  const que = [n ? `${n} parada${n === 1 ? '' : 's'} marcada${n === 1 ? '' : 's'}` : '', ps.length ? `${ps.length} pedido${ps.length === 1 ? '' : 's'} (${esc(ps.map(x => x.cliente).join(', '))})` : '',
    vs ? `${vs} venta${vs === 1 ? '' : 's'} en la calle` : ''].filter(Boolean).join(' y ');
  const rs = rechazos();
  el.innerHTML = (que ? `<p class="aviso rp-sin-senal">📶 ${que} sin señal: se suben solos cuando vuelve.
    <button class="btn chico" id="rp-subir">Subir ahora</button></p>` : '')
    + (rs.length ? `<p class="aviso mal">⚠️ ${rs.length === 1 ? '1 cosa hecha en este celular no se pudo subir' : `${rs.length} cosas hechas en este celular no se pudieron subir`}: hay que anotarla${rs.length === 1 ? '' : 's'} a mano.
    <button class="btn chico" id="rp-rechazos">Ver</button></p>` : '');
  if (que) $('#rp-subir', el).onclick = () => subirCola();
  if (rs.length) $('#rp-rechazos', el).onclick = () => verRechazos(() => pintarCola(el));
}
function verRechazos(despues) {
  const rs = rechazos();
  const m = modal('No se pudieron subir', `<p class="muted">Se hicieron en este celular, pero la base no las aceptó (por ejemplo, porque la hoja de ruta ya
      se rindió desde otro aparato). No se registraron: anotalas a mano (la plata y la mercadería) y después sacalas de esta lista.</p>
    <div class="rp-lista">${rs.map((x, k) => `<div class="rp-tarjeta"><div><b>${esc(x.que)}</b></div>
      <div class="muted chico">${new Date(x.cuando).toLocaleString('es-AR', { hourCycle: 'h23' })}</div><div class="mal chico">${esc(x.error)}</div>
      <div class="fila"><button class="btn chico primario" data-reintentar-rechazo="${k}">Volver a intentar</button><button class="btn chico" data-sacar-rechazo="${k}">Ya lo anoté: sacar</button></div></div>`).join('')}</div>
    <div class="fila fin"><button class="btn" data-cerrar>Cerrar</button></div>`, { ancho: true });
  $$('[data-reintentar-rechazo]', m.el).forEach(b => b.onclick = async () => {
    m.cerrar();
    await reintentarRechazo(rs[+b.dataset.reintentarRechazo]);
    if (rechazos().length) verRechazos(despues); else { aviso('Listo: se volvió a mandar', 'ok'); despues?.(); }
  });
  $$('[data-sacar-rechazo]', m.el).forEach(b => b.onclick = async () => {
    const x = rs[+b.dataset.sacarRechazo];
    if (!await confirmar('Sacar de la lista', `¿Ya anotaste ${x.que}? Se saca de este celular y no se puede recuperar.`, 'Sacar')) return;
    escribir(claveRechazos(), rechazos().filter(y => y.cuando !== x.cuando || y.que !== x.que));
    m.cerrar(); despues?.();
    if (rechazos().length) verRechazos(despues);
  });
}

// Para los PDF de la hoja de ruta: cada renglón con su bulto y código (del catálogo) y la condición frente al IVA del cliente
const conDatos = items => (items || []).map(x => { const p = cat.producto(x.producto_id); return { ...x, bulto: x.bulto ?? p?.bulto, codigo: x.codigo ?? p?.codigo }; });
const paraPdf = s => ({ ...s, carga: conDatos(s.carga),
  paradas: s.paradas.map(p => ({ ...p, items: conDatos(p.items), iva: p.condicion_iva && +p.condicion_iva !== 5 ? IVA[p.condicion_iva] : '' })) });

// Salir a repartir lo pedido sin recorrido (mayorista). Se tildan los pedidos que salen (de entrada, los de hoy, los
// atrasados y los "cuanto antes"; los de otro día, sin tildar), se acomodan en el orden de la vuelta (de entrada, por
// localidad y dirección) y se sale: una hoja de ruta con una parada por cliente en ese orden (crear_envio), con su hoja de
// carga y sus remitos.
function formSalirConPedidos(pend, ctx, alCrear, vender = false) {
  const extra = [];   // la carga para vender en la calle: [{ producto_id, nombre, cantidad }]
  const hoy = new Date().toLocaleDateString('sv');
  const clave = p => [p.localidad || '~', p.direccion || '~', p.cliente].map(x => x.toLowerCase());
  const orden = [...pend].sort((a, b) => { const x = clave(a), y = clave(b);
    for (let i = 0; i < 3; i++) { const c = x[i].localeCompare(y[i], 'es'); if (c) return c; } return a.numero - b.numero; });
  const marcados = new Set(orden.filter(p => !p.fecha || p.fecha <= hoy).map(p => p.id));
  const m = modal(vender ? '🚛 Salir a vender' : '🚚 Salir con pedidos', `<form class="form" id="f-sal-p">
      <label>Repartidor<select class="input" name="repartidor">${(ctx.usuarios || []).map(u => `<option value="${u.id}" ${u.id === ctx.yo.id ? 'selected' : ''}>${esc(u.nombre)}</option>`).join('')}</select></label>
      ${orden.length ? `<h3>Pedidos</h3><p class="muted chico">Tildá lo que sale ahora y acomodalo en el orden de la vuelta con ↑ ↓: así queda la hoja de ruta.</p>
      <div id="sp-lista" class="tabla-caja"></div>` : '<div id="sp-lista" hidden></div>'}
      <details class="sp-vender" ${vender ? 'open' : ''}><summary><b>🚛 Carga para vender en la calle</b> <span class="muted chico">(opcional)</span></summary>
        <p class="muted chico">Lo que sube al vehículo además de los pedidos, para vender a cualquiera en la calle. Al salir baja del stock (los pedidos también);
          al rendir se cuenta lo que volvió y se ve si falta algo.</p>
        <div id="sp-extra"></div>
        <label>Agregar producto<input class="input" id="sp-buscar" placeholder="Buscá por nombre o código" autocomplete="off"></label>
        <div class="rp-elegir" id="sp-res"></div></details>
      <p id="sp-carga" class="chico"></p>
      <div class="fila fin"><button type="button" class="btn" data-cerrar>Cancelar</button><button class="btn primario" id="sp-salir">Salir</button></div></form>`, { ancho: true });
  const pintar = () => {
    const sel = orden.filter(p => marcados.has(p.id));
    $('#sp-lista', m.el).innerHTML = `<table class="tabla"><tbody>${orden.map((p, k) => `<tr>
        <td><input type="checkbox" data-ped="${p.id}" ${marcados.has(p.id) ? 'checked' : ''} aria-label="Sale el pedido de ${esc(p.cliente)}"></td>
        <td><b>${esc(p.cliente)}</b> <span class="muted chico">N.º ${p.numero}${p.fecha ? ` · para ${p.fecha === hoy ? 'hoy' : p.fecha < hoy ? `el ${fechaCorta(p.fecha)} (atrasado)` : `el ${fechaCorta(p.fecha)}`}` : ''}</span>
          <div class="muted chico">${esc([p.direccion, p.localidad].filter(Boolean).join(', ') || 'sin dirección')}</div>
          <div class="chico">${esc(textoPedido(p.items))}</div></td>
        <td class="num nowrap">${plata(p.total)}<div><button type="button" class="btn chico" data-subir="${k}" ${k ? '' : 'disabled'} title="Antes">↑</button><button type="button" class="btn chico" data-bajar="${k}" ${k < orden.length - 1 ? '' : 'disabled'} title="Después">↓</button></div></td></tr>`).join('')}</tbody></table>`;
    const carga = new Map();
    for (const p of sel) for (const x of p.items) { const y = carga.get(x.producto_id); if (y) y.cantidad += +x.cantidad; else carga.set(x.producto_id, { ...x, cantidad: +x.cantidad }); }
    for (const x of extra.filter(x => +x.cantidad > 0)) { const y = carga.get(x.producto_id); if (y) y.cantidad += +x.cantidad; else carga.set(x.producto_id, { ...x, cantidad: +x.cantidad }); }
    const n = new Set(sel.map(p => p.cliente_id)).size, conExtra = extra.some(x => +x.cantidad > 0);
    $('#sp-carga', m.el).innerHTML = carga.size ? `<b>${conExtra ? 'Sube al vehículo' : 'Carga'}:</b> ${esc(textoPedido([...carga.values()].sort((a, b) => a.nombre.localeCompare(b.nombre, 'es'))))}
      ${sel.length ? `<br>${n} cliente${n === 1 ? '' : 's'} · total ${plata(sel.reduce((a, p) => a + +p.total, 0))}` : ''}`
      : `<span class="muted">${orden.length ? 'Tildá al menos un pedido o cargá mercadería para vender.' : 'Cargá la mercadería para vender.'}</span>`;
    $('#sp-salir', m.el).textContent = conExtra ? 'Salir a vender' : sel.length ? `Salir con ${n} cliente${n === 1 ? '' : 's'}` : 'Salir';
    $('#sp-extra', m.el).innerHTML = extra.length ? `<table class="tabla pr-tabla"><tbody>${extra.map((x, k) => { const b = cat.producto(x.producto_id)?.bulto;
      return `<tr><td>${esc(x.nombre)}<div class="muted chico"><span class="${+x.cantidad > (cat.producto(x.producto_id)?.stock ?? 0) ? 'mal' : ''}">stock ${cant(cat.producto(x.producto_id)?.stock ?? 0)}</span>${b ? ` · <button type="button" class="link chico" data-ex-bulto="${k}">${textoBotonBulto(x.cantidad, b)}</button>` : ''}${enBultos(x.cantidad, b) ? ` · ${enBultos(x.cantidad, b)}` : ''}</div></td>
        <td class="num nowrap"><input class="input pf-cant" data-ex="${k}" inputmode="decimal" value="${x.cantidad}"> <button type="button" class="btn chico peligro" data-ex-quitar="${k}" title="Sacar">✕</button></td></tr>`; }).join('')}</tbody></table>` : '';
    $$('[data-ex]', m.el).forEach(i => {
      i.oninput = () => { extra[+i.dataset.ex].cantidad = numero(i.value) || 0; };
      i.onchange = () => { const x = extra[+i.dataset.ex], b = cat.producto(x.producto_id)?.bulto; if (b && /b/i.test(i.value)) x.cantidad = cantidadConBultos(i.value, b) || 0; pintar(); };
    });
    $$('[data-ex-bulto]', m.el).forEach(b => b.onclick = () => { const x = extra[+b.dataset.exBulto], bu = +cat.producto(x.producto_id)?.bulto; if (bu) x.cantidad = sumarBulto(x.cantidad, bu); pintar(); });
    $$('[data-ex-quitar]', m.el).forEach(b => b.onclick = () => { extra.splice(+b.dataset.exQuitar, 1); pintar(); });
    $$('[data-ped]', m.el).forEach(i => i.onchange = () => { if (i.checked) marcados.add(+i.dataset.ped); else marcados.delete(+i.dataset.ped); pintar(); });
    $$('[data-subir]', m.el).forEach(b => b.onclick = () => { const k = +b.dataset.subir; [orden[k - 1], orden[k]] = [orden[k], orden[k - 1]]; pintar(); });
    $$('[data-bajar]', m.el).forEach(b => b.onclick = () => { const k = +b.dataset.bajar; [orden[k + 1], orden[k]] = [orden[k], orden[k + 1]]; pintar(); });
  };
  $('#sp-buscar', m.el).oninput = () => {
    const t = $('#sp-buscar', m.el).value.trim();
    const res = t ? (cat.porCodigoDeBarras(t) ? [cat.porCodigoDeBarras(t)] : cat.buscar(t, 6)) : [];
    $('#sp-res', m.el).innerHTML = res.map(p => `<button type="button" class="rp-op" data-id="${p.id}"><b>${esc(p.nombre)}</b>
      <span class="muted chico">stock ${cant(p.stock)}${+p.bulto >= 2 ? ` · bulto de ${p.bulto}` : ''}</span></button>`).join('');
    $$('#sp-res .rp-op', m.el).forEach(b => b.onclick = () => {
      const p = cat.producto(+b.dataset.id), ya = extra.find(x => x.producto_id === p.id);
      if (ya) ya.cantidad += +p.bulto >= 2 ? +p.bulto : 1; else extra.push({ producto_id: p.id, nombre: p.nombre, cantidad: +p.bulto >= 2 ? +p.bulto : 1 });
      $('#sp-buscar', m.el).value = ''; $('#sp-res', m.el).innerHTML = ''; pintar();
    });
  };
  $('#f-sal-p', m.el).onsubmit = ev => {
    ev.preventDefault();
    const ids = orden.filter(p => marcados.has(p.id)).map(p => p.id), carga = extra.filter(x => +x.cantidad > 0);
    if (!ids.length && !carga.length) return aviso(orden.length ? 'Tildá al menos un pedido o cargá mercadería para vender' : 'Cargá la mercadería para vender');
    correr(async () => {
      const s = await llamar('crear_envio', { p: { repartidor_id: +$('#f-sal-p', m.el).repartidor.value, pedidos: ids,
        carga: carga.map(x => ({ producto_id: x.producto_id, cantidad: +x.cantidad })) } });
      m.cerrar(); aviso(carga.length ? 'Listo: la carga bajó del stock y ya está la hoja de ruta. Para vender, "💵 Vender"' : 'Listo: ya está la hoja de ruta. Arriba están la hoja de carga y los remitos', 'ok'); alCrear(s);
    });
  };
  pintar();
}

const ESTADO = { pendiente: ['⏳', 'Pendiente'], entregado: ['✅', 'Entregado'], no_estaba: ['🚪', 'No estaba'], no_quiso: ['✋', 'No quiso'] };

async function hojaDeRuta(vista, ctx, id, volver) {
  let s;
  await cargarParaVender(ctx).catch(() => {});   // envases: qué producto va en qué envase
  try { s = await pedir('salida', { p_id: id }); guardarSalida(s); }
  catch (e) {
    if (e.codigo !== 'red') throw e;
    sc.marcarSinConexion();
    s = leer(claveSalida(id), null); if (!s) throw new Error('Sin señal y esta hoja de ruta no está guardada en el celular');
  }
  conLoLocal(s);   // lo marcado y vendido que todavía no subió, encima de lo que vino de la base
  const tot = () => {
    const ent = [...s.paradas.filter(p => p.estado === 'entregado'), ...(s.vehiculo?.ventas || []).filter(v => !v.anulada)];
    return { hechas: s.paradas.filter(p => p.estado !== 'pendiente').length, efectivo: r2(ent.reduce((a, p) => a + +p.efectivo, 0)),
      transferencia: r2(ent.reduce((a, p) => a + +p.transferencia, 0)), vendido: r2(ent.reduce((a, p) => a + importe(p.items), 0)) };
  };
  const nuevas = new Set();   // paradas con un pedido que llegó mientras reparte (se resaltan)
  const pintar = () => {
    const t = tot(), abierta = s.estado === 'abierta';
    const botonesPdf = s.paradas.some(p => p.items.length) ? `<button class="btn" id="rp-carga-pdf" title="Lo que hay que subir al vehículo, sumado, en bultos y unidades, y qué lleva cada cliente (PDF)">📄 Hoja de carga</button>
          <button class="btn" id="rp-remitos" title="Un remito por cliente, para que firme al recibir (PDF)">📄 Remitos</button>` : '';
    vista.innerHTML = `<div class="cabecera"><div><button class="link cf-volver" id="volver">← Reparto</button>
        <h2>${s.recorrido ? esc(s.recorrido) : s.vehiculo ? '🚛 Venta en la calle' : '🚚 Envío'} <span class="muted chico">${fechaCorta(s.fecha)}</span></h2>
        <p class="muted">${esc(s.repartidor || '')} · ${s.paradas.length ? `${t.hechas} de ${s.paradas.length} paradas · ` : ''}cobrado ${plata(t.efectivo)} en efectivo${t.transferencia ? ` y ${plata(t.transferencia)} por transferencia` : ''}
          ${abierta ? '' : ' · <b>rendida</b>'}</p></div>
        ${abierta ? `<div class="acciones">${s.vehiculo ? '<button class="btn primario" id="rp-vender" title="Vender en la calle lo que lleva el vehículo: cobra y entrega en el momento (también sin señal)">💵 Vender</button>' : ''}${botonesPdf}<a class="btn" id="rp-ruta" target="_blank" rel="noopener" ${rutaGoogle(s) ? `href="${rutaGoogle(s)}"` : 'hidden'} title="Abre Google Maps con las paradas que faltan, en orden (hasta 10)">🗺️ Ruta</a>
          ${'Notification' in window && Notification.permission === 'default' ? '<button class="btn" id="rp-notif" title="Que el celular avise si desde el local te suman un pedido">🔔 Avisarme</button>' : ''}
          ${ctx.yo.rol === 'admin' ? `<button class="btn primario" id="rp-rendir">Rendir</button>${s.paradas.some(p => p.estado === 'entregado') ? '' : '<button class="btn peligro" id="rp-anular">Anular salida</button>'}` : ''}</div>`
          : `<div class="acciones">${botonesPdf}<button class="btn" id="rp-ver-rendicion">Ver la rendición</button></div>`}</div>
      <div id="rp-cola"></div>
      ${s.vehiculo ? vehiculoHtml(s) : s.carga.length ? `<details class="rp-carga"><summary>Carga: ${esc(textoPedido(s.carga))}</summary></details>` : ''}
      <ol class="rp-paradas">${s.paradas.map(p => { const [ico, txt] = ESTADO[p.estado]; return `<li class="rp-parada ${p.estado}${nuevas.has(p.id) && p.estado === 'pendiente' ? ' nueva' : ''}" data-id="${p.id}">
        <div class="rp-p-cab"><b>${nuevas.has(p.id) && p.estado === 'pendiente' ? '🆕 ' : ''}${esc(p.cliente)}</b> <span class="rp-estado">${ico} ${txt}</span></div>
        <div class="muted chico">${p.lat != null ? `<a href="https://www.google.com/maps/dir/?api=1&destination=${p.lat},${p.lng}" target="_blank" rel="noopener">🧭 Cómo llegar</a>${p.direccion ? ' · ' + esc(p.direccion) : ''}`
            : p.direccion ? `<a href="https://www.google.com/maps/search/?api=1&query=${encodeURIComponent(p.direccion)}" target="_blank" rel="noopener">📍 ${esc(p.direccion)}</a>` : 'sin dirección'}
          ${abierta ? ` · <button class="link" data-ubicar="${p.id}" title="Estando en la puerta: guarda la ubicación del celular como la del cliente">📌 ${p.lat != null ? 'Cambiar ubicación' : 'Guardar ubicación'}</button>` : ''}
          ${p.telefono ? ` · <a href="tel:${esc(p.telefono)}">📞 ${esc(p.telefono)}</a> · <a href="https://wa.me/${telefonoWhatsApp(p.telefono)}" target="_blank" rel="noopener">WhatsApp</a>` : ''}
          ${p.notas_cliente ? ' · ' + esc(p.notas_cliente) : ''}</div>
        <div class="chico">${p.items.length ? `🧾 ${esc(textoPedido(p.items))}${p.estado === 'entregado' ? ` · ${plata(importe(p.items))}` : ''} · <button class="link" data-remito="${p.id}" title="El remito de este cliente (PDF)">📄 Remito</button>` : '<span class="muted">sin pedido</span>'}
          ${+p.saldo > 0.004 ? ` · <span class="mal">debe ${plata(p.saldo)}</span>` : ''}</div>
        ${(p.pedidos || []).map(x => `<div class="chico rp-pedido-nota">📦 Pedido: ${esc(textoPedido(x.items))}${x.nota ? ` · <b>${esc(x.nota)}</b>` : ''}</div>`).join('')}
        ${p.estado === 'entregado' ? `<div class="chico ok">Cobró ${plata(p.efectivo)}${+p.transferencia ? ` + ${plata(p.transferencia)} transf.` : ''}${aCuenta(p) > 0.004 ? ` · a cuenta ${plata(aCuenta(p))}` : ''}</div>` : ''}
        ${p.nota ? `<div class="chico muted">📝 ${esc(p.nota)}</div>` : ''}
        ${abierta ? `<div class="fila rp-p-acc">${p.estado === 'pendiente' ? `<button class="btn primario" data-entregar="${p.id}">Entregado</button>
          <button class="btn" data-marcar="${p.id}" data-estado="no_estaba">No estaba</button><button class="btn" data-marcar="${p.id}" data-estado="no_quiso">No quiso</button>`
          : `<button class="btn chico" data-entregar="${p.id}">Cambiar</button>${p.estado !== 'entregado' ? '' : ''}<button class="btn chico" data-marcar="${p.id}" data-estado="pendiente">Volver a pendiente</button>`}</div>` : ''}
      </li>`; }).join('')}</ol>
      ${abierta ? `<div class="rp-otro"><button class="btn" id="rp-otro">+ Sumar un cliente a esta hoja de ruta</button>
        <span class="muted chico">Si en el camino alguien pide algo y no estaba en la lista.</span></div>` : ''}`;
    pintarCola($('#rp-cola'));
    $('#volver').onclick = volver;
    if ($('#rp-carga-pdf')) $('#rp-carga-pdf').onclick = () => correr(() => pdfHojaDeCarga(paraPdf(s), ctx));
    // las ventas en la calle: el remito de cada una y anularla (la que no subió todavía, se saca del celular)
    $$('[data-remito-venta]', vista).forEach(b => b.onclick = () => correr(() => { const v = s.vehiculo.ventas.find(x => x.clave === b.dataset.remitoVenta);
      return pdfRemitos(s, [{ ...v, cliente: v.cliente || 'Consumidor final', items: conDatos(v.items), pedidos: [], iva: v.condicion_iva && +v.condicion_iva !== 5 ? IVA[v.condicion_iva] : '' }], ctx); }));
    $$('[data-anular-venta]', vista).forEach(b => b.onclick = async () => {
      const v = s.vehiculo.ventas.find(x => x.clave === b.dataset.anularVenta);
      if (!await confirmar('Anular la venta', `¿Anular la venta a ${v.cliente || 'consumidor final'} por ${plata(v.importe)}? La mercadería queda en el vehículo y no se rinde.`, 'Anular')) return;
      if (v.pendiente) { escribir(claveVentas(), colaVentas().filter(x => x.clave !== v.clave)); s.vehiculo.ventas = s.vehiculo.ventas.filter(x => x !== v); guardarSalida(s); pintar(); return; }
      correr(async () => { s = ventasEnCola(await llamar('anular_venta_calle', { p_id: v.id })); guardarSalida(s); pintar(); });
    });
    if ($('#rp-remitos')) $('#rp-remitos').onclick = () => correr(() => { const x = paraPdf(s);
      return pdfRemitos(x, x.paradas.filter(p => p.items.length && !['no_estaba', 'no_quiso'].includes(p.estado)), ctx); });
    $$('[data-remito]', vista).forEach(b => b.onclick = () => correr(() => { const x = paraPdf(s); return pdfRemitos(x, x.paradas.filter(p => p.id === +b.dataset.remito), ctx); }));
    if (!abierta) { $('#rp-ver-rendicion').onclick = () => formRendir(s, ctx, null); return; }
    if ($('#rp-vender')) $('#rp-vender').onclick = () => formVentaCalle(s, ctx, (datos, venta) => {
      s.vehiculo.ventas.push({ ...venta, pendiente: true }); guardarSalida(s); pintar();
      encolarVenta({ salida: s.id, clave: datos.clave, datos, venta });
    });
    if ($('#rp-notif')) $('#rp-notif').onclick = () => Notification.requestPermission().then(p => { aviso(p === 'granted' ? 'Listo: te avisa si te suman un pedido' : 'Sin permiso: igual se ve en pantalla', p === 'granted' ? 'ok' : 'info'); pintar(); }).catch(() => {});
    if ($('#rp-rendir')) $('#rp-rendir').onclick = () => {
      if (cola().length || colaVentas().length) return aviso('Este celular tiene paradas o ventas sin subir: esperá a que se suban (o tocá "Subir ahora")');
      formRendir(s, ctx, nueva => { s = nueva; guardarSalida(s); pintar(); });
    };
    if ($('#rp-anular')) $('#rp-anular').onclick = async () => {
      if (!await confirmar('Anular salida', 'La hoja de ruta se descarta (no tiene entregas). Después se puede volver a salir con el recorrido.', 'Anular')) return;
      correr(async () => { await llamar('anular_salida', { p_id: s.id }); escribir(claveSalida(s.id), null); aviso('Salida anulada', 'ok'); volver(); });
    };
    $('#rp-otro').onclick = () => correr(async () => {
      await elegirCliente(s.paradas.map(p => p.cliente_id), c => correr(async () => { s = await llamar('agregar_parada', { p_salida_id: s.id, p_cliente_id: c.id }); guardarSalida(s); pintar(); }), ctx.yo.rol === 'admin');
    });
    $$('[data-ubicar]', vista).forEach(b => b.onclick = () => ubicar(s.paradas.find(p => p.id === +b.dataset.ubicar)));
    $$('[data-marcar]', vista).forEach(b => b.onclick = () => marcar(s.paradas.find(p => p.id === +b.dataset.marcar), { estado: b.dataset.estado }));
    $$('[data-entregar]', vista).forEach(b => b.onclick = () => formEntrega(s.paradas.find(p => p.id === +b.dataset.entregar), ctx, datos => marcar(s.paradas.find(p => p.id === +b.dataset.entregar), datos)));
  };
  // marca la parada en pantalla y en el celular al instante, y la sube (o queda en la cola hasta que haya señal)
  const marcar = (pa, datos) => {
    aplicar(pa, datos); guardarSalida(s); pintar();
    encolar(pa.id, datos, pa.cliente);
    if (datos.estado !== 'pendiente') posicion().then(u => { if (u) encolar(pa.id, { ...datos, ubicacion: u }, pa.cliente); });
  };
  // la ubicación del cliente: la del celular, estando en la puerta
  const ubicar = async pa => {
    if (!await confirmar('Guardar ubicación', `¿Estás en la puerta de ${pa.cliente}? Se guarda la ubicación de este celular como la del cliente.`, 'Guardar')) return;
    const u = await posicion(15000);
    if (!u) return aviso('No se pudo leer la ubicación: fijate que el celular tenga el GPS prendido y que el navegador tenga permiso');
    if (u.precision > 100) aviso(`La ubicación es aproximada (±${u.precision} m)`, 'info');
    correr(async () => {
      await llamar('ubicar_cliente', { p_cliente_id: pa.cliente_id, p_lat: u.lat, p_lng: u.lng });
      for (const x of s.paradas) if (x.cliente_id === pa.cliente_id) { x.lat = u.lat; x.lng = u.lng; }
      guardarSalida(s); pintar(); aviso('Ubicación guardada', 'ok');
    });
  };
  alSubir = () => {
    if (!document.body.contains($('#volver'))) return;
    const g = leer(claveSalida(s.id), null);   // lo que subió (ventas en la calle): la hoja como quedó en la base
    if (g && s.vehiculo && !$('.modal-fondo')) { s = ventasEnCola(g); pintar(); } else pintarCola($('#rp-cola'));
  };
  // Pedidos que suman desde el local mientras reparte: cada 45 s (con señal) se vuelve a leer la hoja y se avisa lo nuevo
  clearInterval(refresco);
  refresco = setInterval(async () => {
    if (!$('#volver', vista) || s.estado !== 'abierta') return clearInterval(refresco);
    if (!navigator.onLine || $('.modal-fondo')) return;   // con una ventana abierta, en la próxima vuelta
    let nueva; try { nueva = await llamar('salida', { p_id: s.id }); } catch { return; }
    if (!$('#volver', vista) || $('.modal-fondo') || nueva.estado !== 'abierta') return;
    const antes = new Set(s.paradas.flatMap(p => ['c' + p.cliente_id, ...(p.pedidos || []).map(x => 'p' + x.id)]));
    const enCola = new Map(cola().map(x => [x.parada, x.datos]));
    for (const pa of nueva.paradas) if (enCola.has(pa.id)) aplicar(pa, enCola.get(pa.id));
    ventasEnCola(nueva);
    if (JSON.stringify(nueva.paradas) === JSON.stringify(s.paradas) && JSON.stringify(nueva.vehiculo) === JSON.stringify(s.vehiculo)) return;
    const llegaron = nueva.paradas.filter(p => p.estado === 'pendiente' && (!antes.has('c' + p.cliente_id) || (p.pedidos || []).some(x => !antes.has('p' + x.id))));
    s = nueva; guardarSalida(s);
    for (const p of llegaron) nuevas.add(p.id);
    pintar();
    if (llegaron.length) avisarNuevo(llegaron);
  }, 45000);
  pintar();
  window.scrollTo(0, 0);
}

// ---------- Venta en caliente: el vehículo ----------
// Por producto: lo que subió, lo vendido (entregas y ventas en la calle), lo reservado para los pedidos que faltan entregar
// y lo que queda libre para vender.
function enVehiculo(s) {
  const r = new Map();
  const de = id => { if (!r.has(id)) r.set(id, { producto_id: id, nombre: cat.producto(id)?.nombre || 'Producto', subio: 0, vendido: 0, reservado: 0 }); return r.get(id); };
  for (const x of s.vehiculo.carga) { const y = de(x.producto_id); y.nombre = x.nombre; y.subio += +x.cantidad; }
  for (const p of s.paradas) for (const x of p.items) { if (p.estado === 'entregado') de(x.producto_id).vendido += +x.cantidad; else if (p.estado === 'pendiente') de(x.producto_id).reservado += +x.cantidad; }
  for (const v of s.vehiculo.ventas) if (!v.anulada) for (const x of v.items) de(x.producto_id).vendido += +x.cantidad;
  for (const y of r.values()) y.queda = r2(y.subio - y.vendido - y.reservado);
  return [...r.values()].sort((a, b) => a.nombre.localeCompare(b.nombre, 'es'));
}
function vehiculoHtml(s) {
  const filas = enVehiculo(s), ventas = s.vehiculo.ventas, abierta = s.estado === 'abierta';
  const hayRes = filas.some(y => y.reservado);
  const vu = !abierta && s.vehiculo.vuelve ? new Map(s.vehiculo.vuelve.map(v => [v.producto_id, +v.cantidad])) : null;   // rendida: lo que volvió
  return `<section class="rp-vehiculo"><h3>🚛 En el vehículo</h3>
    <div class="tabla-caja"><table class="tabla"><thead><tr><th>Producto</th><th class="num">Subió</th><th class="num">Vendido</th>${hayRes ? '<th class="num">Para pedidos</th>' : ''}<th class="num">${vu ? 'Volvió' : 'Queda'}</th></tr></thead><tbody>
      ${filas.map(y => { const b = cat.producto(y.producto_id)?.bulto; return `<tr><td>${esc(y.nombre)}</td><td class="num">${cant(y.subio)}</td><td class="num">${cant(y.vendido)}</td>${hayRes ? `<td class="num">${y.reservado ? cant(y.reservado) : ''}</td>` : ''}
        <td class="num ${!vu && y.queda < 0 ? 'mal' : ''}"><b>${cant(vu ? vu.get(y.producto_id) || 0 : y.queda)}</b>${!vu && enBultos(y.queda, b) ? `<div class="muted chico">${enBultos(y.queda, b)}</div>` : ''}</td></tr>`; }).join('')}</tbody></table></div>
    <h3>Ventas en la calle <span class="rp-cuenta">${ventas.filter(v => !v.anulada).length}</span></h3>
    ${ventas.length ? `<div class="rp-lista">${ventas.map(v => `<div class="rp-tarjeta rp-venta-calle ${v.anulada ? 'anulada' : ''}">
        <div class="rp-cab"><span class="rp-nombre">${esc(v.cliente || 'Consumidor final')}</span>${v.anulada ? '<span class="rp-hoy rendida">anulada</span>' : v.pendiente ? '<span class="rp-hoy falta">📶 sin subir</span>' : ''}</div>
        <div class="muted chico">${new Date(v.creado).toLocaleTimeString('es-AR', { hour: '2-digit', minute: '2-digit', hourCycle: 'h23' })} hs${v.por ? ` · ${esc(v.por)}` : ''}</div>
        <div class="chico">🧾 ${esc(textoPedido(v.items))}</div>
        <div class="chico"><b>${plata(v.importe)}</b> · ${[+v.efectivo && `efectivo ${plata(v.efectivo)}`, +v.transferencia && `transf. ${plata(v.transferencia)}`,
          v.importe - v.efectivo - v.transferencia > 0.004 && `a cuenta ${plata(v.importe - v.efectivo - v.transferencia)}`].filter(Boolean).join(' · ')}</div>
        ${v.anulada ? '' : `<div class="fila"><button class="btn chico" data-remito-venta="${v.clave}" title="El remito de esta venta (PDF)">📄 Remito</button>${abierta && !v.venta_id ? `<button class="btn chico peligro" data-anular-venta="${v.clave}">Anular</button>` : ''}</div>`}</div>`).join('')}</div>`
      : `<p class="muted">Todavía no vendió nada en la calle.${abierta ? ' Tocá "💵 Vender".' : ''}</p>`}</section>`;
}

// Vender en la calle lo que lleva el vehículo: a un cliente (con su descuento; lo que no paga queda a cuenta) o a consumidor
// final (paga todo). Solo lo que queda libre en el vehículo. Se guarda en el celular y se sube (sin señal, cuando vuelve).
function formVentaCalle(s, ctx, alGuardar) {
  let cliente = null;
  const filas = [], libre = new Map(enVehiculo(s).map(y => [y.producto_id, y.queda]));
  const precio = p => r2(+p.precio * (1 - (+cliente?.descuento || 0) / 100));
  const m = modal('💵 Venta en la calle', `<form class="form" id="f-vc">
      <div class="fila"><b class="crece" id="vc-cliente"></b><button type="button" class="btn chico" id="vc-elegir">Elegir cliente</button><button type="button" class="btn chico" id="vc-sacar" hidden>Consumidor final</button></div>
      <div id="vc-filas"></div>
      <label>Agregar producto<input class="input" id="vc-buscar" placeholder="Buscá en lo que lleva el vehículo" autocomplete="off"></label>
      <div class="rp-elegir" id="vc-res"></div>
      <p class="rp-total" id="vc-total"></p>
      <div class="fila"><label class="crece">Cobró en efectivo<input class="input grande" name="efectivo" inputmode="decimal"></label>
        <label class="crece">Por transferencia<input class="input" name="transferencia" inputmode="decimal"></label></div>
      <p class="chico" id="vc-cuenta"></p>
      <label>Nota <span class="muted">(opcional)</span><input class="input" name="nota" maxlength="300"></label>
      <div class="fila fin"><button type="button" class="btn" data-cerrar>Cancelar</button><button class="btn primario">Guardar la venta</button></div></form>`, { ancho: true });
  const f = $('#f-vc', m.el), q = n => $(`[name=${n}]`, f);
  let efTocado = false;
  const total = () => r2(filas.reduce((a, x) => a + (+x.cantidad || 0) * x.precio, 0));
  const pintarTotal = () => {
    const t = total();
    if (!efTocado) q('efectivo').value = r2(t - (numero(q('transferencia').value) || 0)) || '';
    $('#vc-total', m.el).innerHTML = `Total: <b>${plata(t)}</b>${+cliente?.descuento ? ` <span class="muted chico">(con el ${cant(cliente.descuento)}% del cliente)</span>` : ''}`;
    const resto = r2(t - (numero(q('efectivo').value) || 0) - (numero(q('transferencia').value) || 0));
    $('#vc-cuenta', m.el).innerHTML = resto > 0.004 ? (cliente ? `Queda <b>a cuenta</b> de ${esc(cliente.nombre)}: ${plata(resto)}` : `<span class="mal">Faltan ${plata(resto)}: sin cliente se cobra todo</span>`)
      : resto < -0.004 ? (cliente ? `Pagó ${plata(-resto)} de más (va a su cuenta).` : `<span class="mal">Cobró ${plata(-resto)} de más: sin cliente se cobra justo el total</span>`) : '';
  };
  const pintarCliente = () => {
    $('#vc-cliente', m.el).innerHTML = cliente ? `${esc(cliente.nombre)}${+cliente.descuento ? ` <span class="ok chico">−${cant(cliente.descuento)}%</span>` : ''}` : 'Consumidor final';
    $('#vc-sacar', m.el).hidden = !cliente;
  };
  const pintarFilas = () => {
    $('#vc-filas', m.el).innerHTML = filas.length ? `<table class="tabla pr-tabla"><tbody>${filas.map((x, k) => { const b = cat.producto(x.producto_id)?.bulto;
      return `<tr><td>${esc(x.nombre)}<div class="muted chico">${plata(x.precio)} c/u · quedan ${cant(libre.get(x.producto_id) ?? 0)}${b ? ` · <button type="button" class="link chico" data-bulto="${k}">${textoBotonBulto(x.cantidad, b)}</button>` : ''}${enBultos(x.cantidad, b) ? ` · ${enBultos(x.cantidad, b)}` : ''}</div></td>
        <td class="num nowrap"><input class="input pf-cant" data-k="${k}" inputmode="decimal" value="${x.cantidad}"> <button type="button" class="btn chico peligro" data-quitar="${k}" title="Sacar">✕</button>
          <div class="chico" data-imp="${k}">${plata(x.cantidad * x.precio)}</div></td></tr>`; }).join('')}</tbody></table>` : '<p class="muted">Agregá lo que compra.</p>';
    $$('.pf-cant[data-k]', m.el).forEach(i => {
      i.oninput = () => { const k = +i.dataset.k; filas[k].cantidad = numero(i.value) || 0; $(`[data-imp="${k}"]`, m.el).textContent = plata(filas[k].cantidad * filas[k].precio); pintarTotal(); };
      i.onchange = () => { const x = filas[+i.dataset.k], b = cat.producto(x.producto_id)?.bulto; if (b && /b/i.test(i.value)) { x.cantidad = cantidadConBultos(i.value, b) || 0; pintarFilas(); } };
    });
    $$('[data-bulto]', m.el).forEach(b => b.onclick = () => { const x = filas[+b.dataset.bulto], bu = +cat.producto(x.producto_id)?.bulto; if (bu) x.cantidad = sumarBulto(x.cantidad, bu); pintarFilas(); });
    $$('[data-quitar]', m.el).forEach(b => b.onclick = () => { filas.splice(+b.dataset.quitar, 1); pintarFilas(); });
    pintarTotal();
  };
  $('#vc-elegir', m.el).onclick = () => elegirCliente([], c => { cliente = c; filas.forEach(x => { x.precio = precio(cat.producto(x.producto_id) || x); }); pintarCliente(); pintarFilas(); }, ctx.yo.rol === 'admin');
  $('#vc-sacar', m.el).onclick = () => { cliente = null; filas.forEach(x => { x.precio = precio(cat.producto(x.producto_id) || x); }); pintarCliente(); pintarFilas(); };
  q('efectivo').oninput = () => { efTocado = true; pintarTotal(); };
  q('transferencia').oninput = pintarTotal;
  $('#vc-buscar', m.el).oninput = () => {
    const t = $('#vc-buscar', m.el).value.trim();
    const res = (t ? (cat.porCodigoDeBarras(t) ? [cat.porCodigoDeBarras(t)] : cat.buscar(t, 20)) : []).filter(p => libre.has(p.id)).slice(0, 6);
    $('#vc-res', m.el).innerHTML = t && !res.length ? '<p class="muted chico">No está en el vehículo.</p>' : res.map(p => `<button type="button" class="rp-op" data-id="${p.id}"><b>${esc(p.nombre)}</b>
      <span class="muted chico">${plata(precio(p))} · quedan ${cant(libre.get(p.id))}${+p.bulto >= 2 ? ` · bulto de ${p.bulto}` : ''}</span></button>`).join('');
    $$('#vc-res .rp-op', m.el).forEach(b => b.onclick = () => {
      const p = cat.producto(+b.dataset.id), ya = filas.find(x => x.producto_id === p.id);
      if (ya) ya.cantidad += 1; else filas.push({ producto_id: p.id, nombre: p.nombre, cantidad: 1, precio: precio(p), lista: +p.precio });
      $('#vc-buscar', m.el).value = ''; $('#vc-res', m.el).innerHTML = ''; pintarFilas();
    });
  };
  f.onsubmit = ev => {
    ev.preventDefault();
    const items = filas.filter(x => +x.cantidad > 0);
    if (!items.length) return aviso('Agregá lo que compra');
    for (const x of items) if (x.cantidad > (libre.get(x.producto_id) ?? 0) + 0.0005) return aviso(`En el vehículo quedan ${cant(libre.get(x.producto_id) ?? 0)} de "${x.nombre}"`);
    const t = total(), ef = numero(q('efectivo').value) || 0, tr = numero(q('transferencia').value) || 0;
    if (ef < 0 || tr < 0) return aviso('Los importes no pueden ser negativos');
    if (!cliente && Math.abs(ef + tr - t) > 0.004) return aviso('Sin cliente se cobra justo el total: para dejar algo a cuenta, elegí el cliente');
    const datos = { clave: crypto.randomUUID(), cliente_id: cliente?.id ?? null, items: items.map(x => ({ producto_id: x.producto_id, cantidad: +x.cantidad, precio: x.precio })),
      efectivo: ef, transferencia: tr, nota: q('nota').value };
    const venta = { clave: datos.clave, cliente_id: datos.cliente_id, cliente: cliente?.nombre || null, descuento: cliente?.descuento ?? null, direccion: cliente?.direccion, localidad: cliente?.localidad,
      doc_tipo: cliente?.doc_tipo, documento: cliente?.documento, condicion_iva: cliente?.condicion_iva,
      items: items.map(x => ({ producto_id: x.producto_id, nombre: x.nombre, cantidad: +x.cantidad, precio: x.precio, lista: x.lista })), efectivo: ef, transferencia: tr,
      importe: t, nota: datos.nota || null, creado: new Date().toISOString(), por: ctx.yo.nombre, anulada: false };
    m.cerrar(); aviso(`Venta guardada: ${plata(t)}`, 'ok');
    alGuardar(datos, venta);
  };
  pintarCliente(); pintarFilas();
}

// La rendición: lo que salió y lo que volvió, lo cobrado, lo que queda a cuenta y el efectivo que entrega el repartidor.
// Con alRendir: rinde (cada entrega pasa a ser venta del cliente y la plata entra a la caja del turno); sin: solo muestra.
function formRendir(s, ctx, alRendir) {
  // las ventas en la calle cuentan como entregas (sin envases)
  const calle = (s.vehiculo?.ventas || []).filter(v => !v.anulada).map(v => ({ ...v, estado: 'entregado', calle: true, cliente: v.cliente || 'Consumidor final', envases: [] }));
  const ent = [...s.paradas.filter(p => p.estado === 'entregado'), ...calle];
  const tipos = tiposDeEnvase();
  const cargoEnv = p => r2((p.envases || []).reduce((a, e) => { const t = tipos.find(x => x.id === e.tipo_id), dif = e.entregados - e.retirados; if (!t || dif <= 0) return a;
    const modo = e.modo || t.modo; return a + (modo === 'deposito' ? dif * t.precio_deposito : modo === 'venta' ? dif * t.precio_venta : 0); }, 0));
  const total = p => r2(importe(p.items) + cargoEnv(p));
  const sum = f => r2(ent.reduce((a, p) => a + f(p), 0));
  const esperado = sum(p => +p.efectivo), transf = sum(p => +p.transferencia), vendido = sum(total), cuenta = sum(p => Math.max(0, total(p) - +p.efectivo - +p.transferencia));
  // la mercadería: salió (carga) contra lo entregado
  const prod = new Map();
  for (const c of s.carga) prod.set(c.producto_id, { nombre: c.nombre, salio: +c.cantidad, dejo: 0 });
  for (const p of ent) for (const x of p.items) { const r = prod.get(x.producto_id) || { nombre: x.nombre, salio: 0, dejo: 0 }; r.dejo += +x.cantidad; prod.set(x.producto_id, r); }
  const env = new Map();
  for (const p of ent) for (const e of p.envases || []) { const r = env.get(e.tipo_id) || { nombre: tipos.find(t => t.id === e.tipo_id)?.nombre || 'Envase', dejo: 0, trajo: 0 }; r.dejo += e.entregados; r.trajo += e.retirados; env.set(e.tipo_id, r); }
  // con carga: lo que subió, lo vendido (entregas y calle) y lo que debe volver; rendida, lo que volvió
  const textoFalta = d => Math.abs(d) < 0.0005 ? '✅' : d > 0 ? `<span class="mal">${cant(d)}</span>` : `sobran ${cant(-d)}`;
  const vehic = s.vehiculo ? enVehiculo({ ...s, paradas: s.paradas.map(p => p.estado === 'pendiente' ? { ...p, estado: 'no_estaba' } : p) })
    .map(y => ({ ...y, debe: r2(y.subio - y.vendido), volvio: +(s.vehiculo.vuelve || []).find(v => v.producto_id === y.producto_id)?.cantidad || 0 })) : [];
  const m = modal(alRendir ? `Rendir ${s.recorrido || 'la salida'}` : `Rendición de ${s.recorrido || 'la salida'}`, `<div class="rp-rendir">
    <div class="tabla-caja"><table class="tabla"><thead><tr><th>Cliente</th><th class="num">Total</th><th class="num">Efectivo</th><th class="num">Transf.</th><th class="num">A cuenta</th></tr></thead><tbody>
      ${[...s.paradas, ...calle].map(p => p.estado === 'entregado' ? `<tr><td>${p.calle ? '🛒 ' : ''}${esc(p.cliente)}${p.calle ? '' : dondeSeMarco(p)}<div class="muted chico">${esc(textoPedido(p.items))}${cargoEnv(p) ? ` + envases ${plata(cargoEnv(p))}` : ''}</div></td>
        <td class="num">${plata(total(p))}</td><td class="num">${+p.efectivo ? plata(p.efectivo) : ''}</td><td class="num">${+p.transferencia ? plata(p.transferencia) : ''}</td>
        <td class="num">${total(p) - p.efectivo - p.transferencia > 0.004 ? plata(total(p) - p.efectivo - p.transferencia) : ''}</td></tr>`
        : `<tr class="muted"><td>${esc(p.cliente)}${dondeSeMarco(p)}</td><td colspan="4">${ESTADO[p.estado][0]} ${ESTADO[p.estado][1]}</td></tr>`).join('')}</tbody>
      <tfoot><tr><th>Total</th><th class="num">${plata(vendido)}</th><th class="num">${plata(esperado)}</th><th class="num">${plata(transf)}</th><th class="num">${plata(cuenta)}</th></tr></tfoot></table></div>
    ${s.vehiculo ? `<h3>🚛 Lo que volvió en el vehículo</h3><p class="muted chico">${alRendir ? 'Contá lo que volvió: lo que no vuelva y no se haya vendido queda como faltante.' : ''}</p>
      <div class="tabla-caja"><table class="tabla"><thead><tr><th>Producto</th><th class="num">Subió</th><th class="num">Vendido</th><th class="num">Debe volver</th><th class="num">Volvió</th><th class="num">Falta</th></tr></thead><tbody>
      ${vehic.map((y, k) => `<tr><td>${esc(y.nombre)}</td><td class="num">${cant(y.subio)}</td><td class="num">${cant(y.vendido)}</td><td class="num">${cant(y.debe)}</td>
        <td class="num">${alRendir ? `<input class="input pf-cant" data-vuelve="${k}" inputmode="decimal" value="${y.debe}">` : cant(y.volvio)}</td><td class="num" data-falta="${k}">${alRendir ? '' : textoFalta(y.debe - y.volvio)}</td></tr>`).join('')}</tbody></table></div>`
    : prod.size ? `<h3>Mercadería</h3><div class="tabla-caja"><table class="tabla"><thead><tr><th>Producto</th><th class="num">Salió</th><th class="num">Entregó</th><th class="num">Vuelve</th></tr></thead><tbody>
      ${[...prod.values()].map(r => `<tr><td>${esc(r.nombre)}</td><td class="num">${cant(r.salio)}</td><td class="num">${cant(r.dejo)}</td><td class="num"><b>${cant(r.salio - r.dejo)}</b></td></tr>`).join('')}</tbody></table></div>` : ''}
    ${env.size ? `<h3>Envases</h3><div class="tabla-caja"><table class="tabla"><thead><tr><th>Envase</th><th class="num">Llenos que dejó</th><th class="num">Vacíos que trajo</th></tr></thead><tbody>
      ${[...env.values()].map(r => `<tr><td>${esc(r.nombre)}</td><td class="num">${r.dejo}</td><td class="num"><b>${r.trajo}</b></td></tr>`).join('')}</tbody></table></div>` : ''}
    ${alRendir ? `<form class="form" id="f-rendir">
      <p>Efectivo que tiene que entregar: <b>${plata(esperado)}</b>${transf ? ` · por transferencia: ${plata(transf)} (revisá que hayan entrado)` : ''}</p>
      <label>Efectivo que entregó el repartidor<input class="input grande" name="contado" inputmode="decimal" value="${esperado}" required></label>
      <p id="rp-dif" class="chico"></p>
      <label>Nota <span class="muted">(opcional)</span><input class="input" name="notas" maxlength="500"></label>
      <p class="muted chico">Al rendir, cada entrega se registra como venta del cliente (lo que quedó a cuenta, en su cuenta corriente) y la plata entra a la caja de tu turno.</p>
      <div class="fila fin"><button type="button" class="btn" data-cerrar>Cancelar</button><button class="btn primario">Rendir</button></div></form>`
      : `<p>Entregó <b>${plata(s.efectivo_contado)}</b> en efectivo${Math.abs(+s.efectivo_contado - esperado) > 0.004 ? ` · ${+s.efectivo_contado > esperado ? 'sobraron' : 'faltaron'} <b>${plata(Math.abs(+s.efectivo_contado - esperado))}</b>` : ' · justo'}.
        ${s.notas ? `<br>📝 ${esc(s.notas)}` : ''}</p><div class="fila fin"><button type="button" class="btn" data-cerrar>Cerrar</button></div>`}</div>`, { ancho: true });
  if (!alRendir) return;
  const f = $('#f-rendir', m.el), dif = () => {
    const d = r2((numero(f.contado.value) || 0) - esperado);
    $('#rp-dif', m.el).innerHTML = Math.abs(d) < 0.005 ? '✅ Justo' : d > 0 ? `Sobran <b>${plata(d)}</b>` : `<span class="mal">Faltan <b>${plata(-d)}</b></span>`;
  };
  f.contado.oninput = dif; dif();
  $$('[data-vuelve]', m.el).forEach(i => { const ver = () => { const y = vehic[+i.dataset.vuelve]; $(`[data-falta="${i.dataset.vuelve}"]`, m.el).innerHTML = textoFalta(y.debe - (numero(i.value) || 0)); };
    i.oninput = ver; ver(); });
  f.onsubmit = ev => {
    ev.preventDefault();
    correr(async () => {
      const vuelve = s.vehiculo ? $$('[data-vuelve]', m.el).map(i => ({ producto_id: vehic[+i.dataset.vuelve].producto_id, cantidad: numero(i.value) || 0 })) : undefined;
      const r = await llamar('rendir_salida', { p_id: s.id, p: { efectivo_contado: numero(f.contado.value) || 0, notas: f.notas.value, vuelve } });
      m.cerrar();
      const falt = (r.faltantes || []).filter(x => +x.cantidad > 0);
      aviso(`Rendida: ${r.ventas} venta${r.ventas === 1 ? '' : 's'} por ${plata(r.total_ventas)}${Math.abs(+r.diferencia) > 0.004 ? ` · ${+r.diferencia > 0 ? 'sobraron' : 'faltaron'} ${plata(Math.abs(r.diferencia))}` : ''}${falt.length ? ` · faltante del vehículo: ${falt.map(x => `${cant(x.cantidad)} ${x.nombre}`).join(', ')}` : ''}`, falt.length ? 'info' : 'ok');
      alRendir(r.salida);
    });
  };
}

// Rendir varias hojas de ruta de una vez: agrupadas por repartidor, el efectivo de cada uno se cuenta una sola vez.
// Todo o nada (rendir_salidas). El detalle de cada hoja (mercadería, envases) se ve rindiéndola sola.
function formRendirJuntas(listas, despues) {
  const grupos = new Map();
  for (const s of listas) { const k = s.repartidor || 'Sin repartidor'; if (!grupos.has(k)) grupos.set(k, []); grupos.get(k).push(s); }
  const hora = s => s.envio && s.creado ? ' ' + new Date(s.creado).toLocaleTimeString('es-AR', { hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }) + ' hs' : '';
  const gs = [...grupos.entries()];
  const m = modal('Rendir hojas de ruta', `<form class="form" id="f-juntas">
    ${gs.map(([rep, ss], g) => `<fieldset class="rp-grupo" data-g="${g}"><legend>🧑 ${esc(rep)}</legend>
      ${ss.map(s => `<label class="rp-hoja-ch"><input type="checkbox" data-id="${s.id}" data-ef="${+s.efectivo}" checked>
        <span>${s.envio ? '🚚 Envío' : esc(s.recorrido || 'Salida')} <span class="muted chico">${fechaCorta(s.fecha)}${hora(s)} · ${s.paradas} parada${s.paradas === 1 ? '' : 's'}</span></span>
        <span class="num">${plata(s.efectivo)}</span></label>`).join('')}
      <p>Tiene que entregar: <b class="rp-esp"></b></p>
      <label>Efectivo que entregó ${esc(rep)}<input class="input grande" data-contado inputmode="decimal"></label>
      <p class="rp-dif chico"></p></fieldset>`).join('')}
    <label>Nota <span class="muted">(opcional, va en cada hoja)</span><input class="input" name="notas" maxlength="500"></label>
    <p class="muted chico">Cada entrega se registra como venta del cliente (lo que quedó a cuenta, en su cuenta corriente) y la plata entra a la caja de tu turno.
      Para ver la mercadería y los envases de una hoja, rendila sola desde su tarjeta.</p>
    <div class="fila fin"><button type="button" class="btn" data-cerrar>Cancelar</button><button class="btn primario" id="rj-ok">Rendir</button></div></form>`, { ancho: true });
  const f = $('#f-juntas', m.el);
  const elegidas = fs => $$('input[type=checkbox]:checked', fs);
  const esperado = fs => r2(elegidas(fs).reduce((a, c) => a + +c.dataset.ef, 0));
  const dif = fs => {
    const d = r2((numero($('[data-contado]', fs).value) || 0) - esperado(fs));
    $('.rp-dif', fs).innerHTML = !elegidas(fs).length ? '' : Math.abs(d) < 0.005 ? '✅ Justo' : d > 0 ? `Sobran <b>${plata(d)}</b>` : `<span class="mal">Faltan <b>${plata(-d)}</b></span>`;
  };
  const total = () => { const n = $$('input[type=checkbox]:checked', f).length; $('#rj-ok', m.el).textContent = `Rendir ${n} hoja${n === 1 ? '' : 's'}`; $('#rj-ok', m.el).disabled = !n; };
  for (const fs of $$('.rp-grupo', f)) {
    const ini = () => { $('.rp-esp', fs).textContent = plata(esperado(fs)); $('[data-contado]', fs).value = esperado(fs); dif(fs); total(); };
    $$('input[type=checkbox]', fs).forEach(c => c.onchange = ini);
    $('[data-contado]', fs).oninput = () => dif(fs);
    ini();
  }
  f.onsubmit = ev => {
    ev.preventDefault();
    const grupos = $$('.rp-grupo', f).map(fs => ({ ids: elegidas(fs).map(c => +c.dataset.id), efectivo_contado: numero($('[data-contado]', fs).value) || 0 })).filter(g => g.ids.length);
    if (!grupos.length) return;
    correr(async () => {
      const r = await llamar('rendir_salidas', { p: { grupos, notas: f.notas.value } });
      m.cerrar();
      aviso(`Rendidas ${r.hojas} hojas: ${r.ventas} venta${r.ventas === 1 ? '' : 's'} por ${plata(r.total_ventas)}${Math.abs(+r.diferencia) > 0.004 ? ` · ${+r.diferencia > 0 ? 'sobraron' : 'faltaron'} ${plata(Math.abs(r.diferencia))}` : ''}`, 'ok');
      for (const g of grupos) for (const id of g.ids) escribir(claveSalida(id), null);
      despues();
    });
  };
}

// Aviso de pedidos nuevos en la hoja de ruta: en pantalla, vibra y, si dio permiso, notificación del celular
function avisarNuevo(paradas) {
  const texto = paradas.map(p => `${p.cliente}: ${textoPedido(p.items)}`).join(' · ');
  aviso('🆕 Pedido nuevo en la hoja de ruta — ' + texto, 'info');
  try { navigator.vibrate?.([300, 150, 300]); } catch { /* nada */ }
  if (!('Notification' in window) || Notification.permission !== 'granted') return;
  const opc = { body: texto, tag: 'reparto-nuevo', icon: 'img/icon-192.png' };
  (navigator.serviceWorker ? navigator.serviceWorker.getRegistration().then(r => r ? r.showNotification('Pedido nuevo en la hoja de ruta', opc) : Promise.reject()) : Promise.reject())
    .catch(() => { try { new Notification('Pedido nuevo en la hoja de ruta', opc); } catch { /* nada */ } });
}

// La posición del celular (o null: sin permiso, sin GPS o tarda demasiado). Solo se pide al marcar o al guardar la de un cliente.
const posicion = (espera = 8000) => new Promise(res => {
  if (!navigator.geolocation) return res(null);
  navigator.geolocation.getCurrentPosition(p => res({ lat: +p.coords.latitude.toFixed(6), lng: +p.coords.longitude.toFixed(6), precision: Math.round(p.coords.accuracy) }),
    () => res(null), { enableHighAccuracy: true, timeout: espera, maximumAge: 30000 });
});
// Google Maps con las paradas que faltan, en orden, desde donde está el celular (hasta 10: el máximo de Google)
function rutaGoogle(s) {
  const lugar = p => p.lat != null ? `${p.lat},${p.lng}` : p.direccion;
  const faltan = s.paradas.filter(p => p.estado === 'pendiente' && lugar(p)).slice(0, 10).map(lugar);
  if (!faltan.length) return '';
  const destino = faltan.pop();
  return `https://www.google.com/maps/dir/?api=1&travelmode=driving&destination=${encodeURIComponent(destino)}${faltan.length ? `&waypoints=${encodeURIComponent(faltan.join('|'))}` : ''}`;
}
// En la rendición: un enlace a dónde estaba el celular al marcar la parada
const dondeSeMarco = p => p.marcada_lat != null ? ` <a class="chico" href="https://www.google.com/maps/search/?api=1&query=${p.marcada_lat},${p.marcada_lng}" target="_blank" rel="noopener" title="Dónde estaba el celular al marcar (±${p.marcada_precision ?? '?'} m)">📍</a>` : '';

const importe = items => r2((items || []).reduce((a, x) => a + (+x.cantidad || 0) * (+x.precio || 0), 0));
const aCuenta = p => r2(importe(p.items) - +p.efectivo - +p.transferencia);
function aplicar(pa, d) {
  pa.estado = d.estado;
  if (d.estado === 'entregado') {
    pa.items = d.items.map(x => ({ ...x, nombre: x.nombre || pa.items.find(y => y.producto_id === x.producto_id)?.nombre || cat.producto(x.producto_id)?.nombre || '' }));
    pa.envases = d.envases || []; pa.efectivo = +d.efectivo || 0; pa.transferencia = +d.transferencia || 0;
  } else { pa.efectivo = 0; pa.transferencia = 0; pa.envases = []; }
  pa.nota = d.nota || null;
}

// Entregado: lo que dejó (arranca con el pedido), los envases (si el negocio los usa) y lo que cobró; el resto queda a cuenta
function formEntrega(pa, ctx, alGuardar) {
  let filas = (pa.items.length ? pa.items : pa.pedido).map(x => ({ producto_id: x.producto_id, nombre: x.nombre, cantidad: +x.cantidad, precio: +x.precio, lista: x.lista, sin_cargo: !!x.sin_cargo }));
  const conEnvases = (ctx.negocio.modulos || []).includes('envases') && tiposDeEnvase().length;
  let envPrevio = pa.envases || [];
  const m = modal(`Entrega a ${pa.cliente}`, `<form class="form" id="f-ent">
      <div id="ent-filas"></div>
      <label>Agregar producto<input class="input" id="ent-buscar" placeholder="Buscá por nombre o código" autocomplete="off"></label>
      <div class="rp-elegir" id="ent-res"></div>
      <div id="ent-env"></div>
      <p class="rp-total" id="ent-total"></p>
      <div class="fila"><label class="crece">Cobró en efectivo<input class="input grande" name="efectivo" inputmode="decimal"></label>
        <label class="crece">Por transferencia<input class="input" name="transferencia" inputmode="decimal"></label></div>
      <p class="chico" id="ent-cuenta"></p>
      <label>Nota <span class="muted">(opcional)</span><input class="input" name="nota" maxlength="300" value="${esc(pa.nota || '')}"></label>
      <div class="fila fin"><button type="button" class="btn" data-cerrar>Cancelar</button><button class="btn primario">Guardar</button></div></form>`, { ancho: true });
  const f = $('#f-ent', m.el), q = n => $(`[name=${n}]`, f);
  let efTocado = pa.estado === 'entregado';
  if (efTocado) { q('efectivo').value = +pa.efectivo || ''; q('transferencia').value = +pa.transferencia || ''; }
  const total = () => r2(filas.reduce((a, x) => a + (+x.cantidad || 0) * x.precio, 0));
  const pintarTotal = () => {
    const t = total();
    if (!efTocado) q('efectivo').value = t || '';
    $('#ent-total', m.el).innerHTML = `Total: <b>${plata(t)}</b>`;
    const resto = r2(t - (numero(q('efectivo').value) || 0) - (numero(q('transferencia').value) || 0));
    $('#ent-cuenta', m.el).innerHTML = resto > 0.004 ? `Queda <b>a cuenta</b> del cliente: ${plata(resto)}` : resto < -0.004 ? `Pagó ${plata(-resto)} de más (va a su cuenta).` : '';
  };
  const pintarEnv = () => {
    if (!conEnvases) return;
    const llenos = envasesDeLaVenta(filas);
    const ids = [...new Set([...Object.keys(llenos).map(Number), ...envPrevio.map(e => e.tipo_id)])];
    $('#ent-env', m.el).innerHTML = ids.length ? `<h3>Envases</h3>${ids.map(id => { const t = tiposDeEnvase().find(x => x.id === id); if (!t) return '';
      // los llenos siguen a los productos; los vacíos, si eran un canje, también
      const pv = envPrevio.find(e => e.tipo_id === id); const ent = llenos[id] ?? pv?.entregados ?? 0;
      return `<div class="fila env-venta" data-tipo="${id}"><b class="crece">${esc(t.nombre)}</b>
        <label>Llenos<input class="input pf-cant" name="env-ent" inputmode="numeric" value="${ent}"></label>
        <label>Vacíos<input class="input pf-cant" name="env-ret" inputmode="numeric" value="${pv && pv.retirados !== pv.entregados ? pv.retirados : ent}"></label>
        <label class="env-modo">Los de más<select class="input" name="env-modo">${Object.entries(MODOS).map(([v, x]) => `<option value="${v}" ${(pv?.modo || t.modo) === v ? 'selected' : ''}>${x}</option>`).join('')}</select></label></div>`; }).join('')}
      <p class="muted chico">El depósito o la venta de envases se cobran al rendir.</p>` : '';
    $$('.env-venta', m.el).forEach(fs => {
      const ent = $('[name=env-ent]', fs), ret = $('[name=env-ret]', fs), modo = $('.env-modo', fs);
      const ver = () => { modo.hidden = !(parseInt(ent.value || 0) > parseInt(ret.value || 0)); };
      let antes = ent.value;
      ent.oninput = () => { if (ret.value === antes) ret.value = ent.value; antes = ent.value; ver(); };
      ret.oninput = ver; ver();
    });
  };
  const envases = () => $$('.env-venta', m.el).map(fs => ({ tipo_id: +fs.dataset.tipo, entregados: parseInt($('[name=env-ent]', fs).value || 0, 10),
    retirados: parseInt($('[name=env-ret]', fs).value || 0, 10), modo: $('[name=env-modo]', fs).value })).filter(e => e.entregados || e.retirados);
  const pintarFilas = () => {
    $('#ent-filas', m.el).innerHTML = filas.length ? `<table class="tabla"><tbody>${filas.map((x, k) => `<tr><td>${esc(x.nombre)}${x.sin_cargo ? ' <span class="ok chico">🎁 sin cargo</span>' : ''}<div class="muted chico">${x.sin_cargo ? '' : plata(x.precio) + ' c/u'}${(b => b ? ` · <button type="button" class="link chico" data-bulto="${k}">${textoBotonBulto(x.cantidad, b)}</button>${enBultos(x.cantidad, b) ? ` · ${enBultos(x.cantidad, b)}` : ''}` : '')(cat.producto(x.producto_id)?.bulto)}</div></td>
      <td class="num nowrap"><button type="button" class="btn chico" data-menos="${k}">−</button> <input class="input pf-cant" data-k="${k}" inputmode="decimal" value="${x.cantidad}"> <button type="button" class="btn chico" data-mas="${k}">+</button></td></tr>`).join('')}</tbody></table>`
      : '<p class="muted">No dejó nada. Agregá productos o tocá Cancelar.</p>';
    $$('.pf-cant[data-k]', m.el).forEach(i => i.oninput = () => { filas[+i.dataset.k].cantidad = numero(i.value) || 0; pintarTotal(); });
    // 2b = 2 bultos (al salir del campo, para no cambiar lo que se está escribiendo)
    $$('.pf-cant[data-k]', m.el).forEach(i => i.onchange = () => { const x = filas[+i.dataset.k], b = cat.producto(x.producto_id)?.bulto;
      if (b && /b/i.test(i.value)) { x.cantidad = cantidadConBultos(i.value, b) || 0; pintarFilas(); } });
    $$('[data-bulto]', m.el).forEach(b => b.onclick = () => { const x = filas[+b.dataset.bulto], bu = +cat.producto(x.producto_id)?.bulto; if (bu) x.cantidad = sumarBulto(x.cantidad, bu); pintarFilas(); });
    $$('[data-menos]', m.el).forEach(b => b.onclick = () => { const x = filas[+b.dataset.menos]; x.cantidad = Math.max(0, x.cantidad - 1); pintarFilas(); });
    $$('[data-mas]', m.el).forEach(b => b.onclick = () => { filas[+b.dataset.mas].cantidad += 1; pintarFilas(); });
    pintarTotal(); envPrevio = conEnvases && $('#ent-env', m.el).children.length ? envases() : envPrevio; pintarEnv();
  };
  $('#ent-buscar', m.el).oninput = () => {
    const t = $('#ent-buscar', m.el).value.trim();
    const res = t ? (cat.porCodigoDeBarras(t) ? [cat.porCodigoDeBarras(t)] : cat.buscar(t, 6)) : [];
    $('#ent-res', m.el).innerHTML = res.map(p => `<button type="button" class="rp-op" data-id="${p.id}"><b>${esc(p.nombre)}</b> <span class="muted chico">${plata(p.precio)}</span></button>`).join('');
    $$('#ent-res .rp-op', m.el).forEach(b => b.onclick = () => {
      const p = cat.producto(+b.dataset.id), ya = filas.find(x => x.producto_id === p.id && !x.sin_cargo);
      // con el descuento fijo del cliente (mayoristas), como lo que ya traía la parada
      if (ya) ya.cantidad += 1; else filas.push({ producto_id: p.id, nombre: p.nombre, cantidad: 1, precio: r2(+p.precio * (1 - (+pa.descuento || 0) / 100)), lista: +p.precio });
      $('#ent-buscar', m.el).value = ''; $('#ent-res', m.el).innerHTML = ''; pintarFilas();
    });
  };
  q('efectivo').oninput = () => { efTocado = true; pintarTotal(); };
  q('transferencia').oninput = () => { efTocado = true; pintarTotal(); };
  f.onsubmit = ev => {
    ev.preventDefault();
    const items = filas.filter(x => +x.cantidad > 0);
    if (!items.length) return aviso('No dejó nada: marcá "No quiso" o agregá productos');
    m.cerrar();
    alGuardar({ estado: 'entregado', items: items.map(x => ({ producto_id: x.producto_id, nombre: x.nombre, cantidad: +x.cantidad, precio: x.sin_cargo ? 0 : x.precio,
      ...(x.lista != null ? { lista: x.lista } : {}), ...(x.sin_cargo ? { sin_cargo: true } : {}) })),
      envases: conEnvases ? envases() : [], efectivo: numero(q('efectivo').value) || 0, transferencia: numero(q('transferencia').value) || 0, nota: q('nota').value.trim() });
  };
  pintarFilas();
}
