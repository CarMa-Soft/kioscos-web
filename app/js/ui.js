// Utilidades de pantalla compartidas por todas las secciones
import { traducir, guardarToken, llamar } from './base.js';

export const $ = (sel, raiz = document) => raiz.querySelector(sel);
export const $$ = (sel, raiz = document) => [...raiz.querySelectorAll(sel)];
export const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const fmtPlata = new Intl.NumberFormat('es-AR', { style: 'currency', currency: 'ARS', minimumFractionDigits: 2, maximumFractionDigits: 2 });
export const plata = n => fmtPlata.format(+n || 0);
export const cant = n => (+n || 0).toLocaleString('es-AR', { maximumFractionDigits: 3 });
export const fecha = iso => iso ? new Date(iso).toLocaleString('es-AR', { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }) : '—';
// Lo mismo con el año (dd/mm/aa hh:mm): para listas que abarcan más de un año (cuentas, ficha de stock)
export const fechaAnio = iso => iso ? new Date(iso).toLocaleString('es-AR', { day: '2-digit', month: '2-digit', year: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }) : '—';
// Fechas de calendario (AAAA-MM-DD: fecha de factura, vencimiento)
export const dia = d => d ? new Date(d + 'T12:00').toLocaleDateString('es-AR', { day: '2-digit', month: '2-digit', year: 'numeric' }) : '—';
export const hoyDia = () => { const d = new Date(); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`; };
export const sumarDias = (d, n) => { const x = new Date(d + 'T12:00'); x.setDate(x.getDate() + (+n || 0)); return `${x.getFullYear()}-${String(x.getMonth() + 1).padStart(2, '0')}-${String(x.getDate()).padStart(2, '0')}`; };
export const diasHasta = d => Math.round((new Date(d + 'T12:00') - new Date(hoyDia() + 'T12:00')) / 864e5);
// "venció hace 5 días" / "vence hoy" / "vence en 3 días"
export const textoVence = d => { const n = diasHasta(d); return n < 0 ? `<span class="mal">venció hace ${-n} día${n === -1 ? '' : 's'}</span>` : n === 0 ? '<span class="mal">vence hoy</span>' : `vence en ${n} día${n === 1 ? '' : 's'}`; };
// Teléfono como lo pide WhatsApp (549 + área + número); '' si no sirve (se elige el contacto en WhatsApp)
export function telefonoWhatsApp(tel) {
  let d = String(tel || '').replace(/\D/g, '').replace(/^00/, '');
  if (d.startsWith('549')) return d;
  if (d.startsWith('54')) return '549' + d.slice(2);
  d = d.replace(/^0/, '');
  // celular con el 15 (área de 2 a 4 cifras + 15 + número): el 15 no va en WhatsApp
  if (d.length === 12) for (const a of [2, 3, 4]) if (d.slice(a, a + 2) === '15') { d = d.slice(0, a) + d.slice(a + 2); break; }
  return d.length === 10 ? '549' + d : '';
}
export const hora = iso => iso ? new Date(iso).toLocaleTimeString('es-AR', { hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }) : '—';
// Número escrito por la persona: acepta coma decimal; vacío = NaN
export const numero = v => {
  let s = String(v ?? '').trim().replace(/\s|\$/g, '');
  if (s.includes(',')) s = s.replace(/\./g, '').replace(',', '.');   // 1.234,50 → 1234.50
  return s === '' ? NaN : +s;
};
export const ROL = { admin: 'Dueño', empleado: 'Empleado' };

export function aviso(texto, tipo = 'mal') {
  const el = $('#aviso');
  el.textContent = texto; el.className = 'aviso flotante ' + tipo; el.hidden = !texto;
  clearTimeout(aviso.t);
  if (texto) aviso.t = setTimeout(() => { el.hidden = true; }, tipo === 'mal' ? 7000 : 3500);
}

// Cargas sin guardar (venta, compra, factura, entrada o salida): viven solo en memoria, así que con algo cargado
// F5 / Ctrl + R no recargan y el navegador pregunta antes de salir (app.js). Cada pantalla anota cómo saberlo.
const cargas = [];
export const cargaSinGuardar = fn => { cargas.push(fn); };
export const hayCargaSinGuardar = () => cargas.some(f => { try { return !!f(); } catch { return false; } });

// Si una acción avisa que venció la sesión del usuario, la app vuelve a pedir usuario y PIN
let alVencerSesion = () => location.reload();
export const siVenceLaSesion = fn => { alVencerSesion = fn; };

// Corre una acción mostrando el error en pantalla
export async function correr(fn) {
  try { return await fn(); } catch (e) {
    const err = e && e.codigo !== undefined ? e : traducir(e);
    if (err.codigo === 'sesion') { guardarToken(null); aviso(err.message); return alVencerSesion(); }
    aviso(err.message);
    return undefined;
  }
}

// ---------- Botón "atrás" (el del celular o el del navegador) ----------
// Cambiar de sección no deja historial (reemplaza la dirección), así "atrás" no recorre una por una las secciones
// visitadas: si hay una ventana abierta la cierra, y si no, sale de la app. Cada ventana deja una entrada en el historial
// para que "atrás" la cierre; las de ventanas cerradas con sus botones se saltean solas.
const abiertas = [];                 // ventanas abiertas, la última arriba
let hashActual = location.hash;
window.addEventListener('hashchange', () => { hashActual = location.hash; });
window.addEventListener('popstate', () => {
  if (location.hash !== hashActual) { hashActual = location.hash; return; }   // cambio de sección, no el botón atrás
  const arriba = abiertas[abiertas.length - 1];
  if (arriba) return arriba.cerrar();
  history.back();   // sin ventanas abiertas: sigue hacia atrás hasta salir de la app
});
// Los enlaces a secciones (#/...) reemplazan la dirección en vez de sumar una entrada al historial
document.addEventListener('click', e => {
  const a = e.target.closest?.('a[href^="#/"]');
  if (!a || e.defaultPrevented || e.button !== 0 || e.ctrlKey || e.metaKey || e.shiftKey) return;
  e.preventDefault();
  if (location.hash !== a.getAttribute('href')) location.replace(a.getAttribute('href'));
});

// Una pantalla adentro de otra (la ficha de un cliente dentro de Clientes): como una ventana, "atrás" y Esc vuelven a la
// anterior (volver). Devuelve { cerrar } para el botón "← Volver". Si se va a otra sección, se olvida sola.
export function subpantalla(volver) {
  history.pushState({ ventana: true }, '');
  let activa = true;
  const quitar = () => {
    activa = false;
    const k = abiertas.indexOf(ventana); if (k >= 0) abiertas.splice(k, 1);
    document.removeEventListener('keydown', tecla); window.removeEventListener('hashchange', quitar);
  };
  const ventana = { cerrar: () => { if (!activa) return; quitar(); volver(); } };
  // Esc vuelve, salvo que haya una ventana abierta encima (esa se cierra primero)
  const tecla = e => { if (e.key === 'Escape' && !document.querySelector('.modal-fondo')) ventana.cerrar(); };
  abiertas.push(ventana);
  document.addEventListener('keydown', tecla);
  window.addEventListener('hashchange', quitar);
  return ventana;
}

// Tarjetas de resumen que llevan al detalle (clase "clic", role="button", tabindex="0"): Enter o espacio = clic.
// Un clic en un enlace o botón de adentro de la tarjeta hace lo suyo, no lo de la tarjeta.
document.addEventListener('keydown', e => {
  const t = e.target;
  if ((e.key === 'Enter' || e.key === ' ') && t?.getAttribute?.('role') === 'button' && !/^(BUTTON|A|INPUT|SELECT|TEXTAREA)$/.test(t.tagName)) { e.preventDefault(); t.click(); }
});
export function tarjeta(el, accion) {
  if (!el) return;
  el.classList.add('clic'); el.setAttribute('role', 'button'); el.tabIndex = 0;
  el.onclick = e => { if (!e.target.closest('a, button, input, select') || e.target === el) accion(); };
}

// Ventana sobre la pantalla. Devuelve { el, cerrar }. Escape, "Cancelar" (data-cerrar) o "atrás" la cierran.
export function modal(titulo, cuerpo, { ancho = false, alCerrar } = {}) {
  const fondo = document.createElement('div');
  fondo.className = 'modal-fondo';
  fondo.innerHTML = `<div class="modal ${ancho ? 'ancho' : ''}" role="dialog" aria-modal="true"><h2>${esc(titulo)}</h2>${cuerpo}</div>`;
  document.body.append(fondo);
  history.pushState({ ventana: true }, '');
  let cerrada = false;
  const cerrar = () => {
    if (cerrada) return;
    cerrada = true;
    const k = abiertas.indexOf(ventana); if (k >= 0) abiertas.splice(k, 1);
    fondo.remove(); document.removeEventListener('keydown', tecla); alCerrar?.();
  };
  const ventana = { cerrar };
  abiertas.push(ventana);
  const tecla = e => { if (e.key === 'Escape') cerrar(); };
  document.addEventListener('keydown', tecla);
  // cualquier botón con data-cerrar cierra la ventana, también los que se dibujan después (como los pasos de Importar)
  fondo.addEventListener('click', e => { if (e.target.closest('[data-cerrar]')) cerrar(); });
  setTimeout(() => $('[autofocus], input, select, button.primario', fondo)?.focus(), 30);
  return { el: fondo, cerrar };
}

// Los campos de PIN no son contraseñas: con type=password el navegador ofrece "usar la contraseña guardada" (la de la cuenta)
// y guardarlos. Se arman como texto (class pin-oculto), con los puntitos por CSS (-webkit-text-security; Chrome, Edge, Safari y
// Firefox nuevo). Tienen que NACER como texto: Chrome sigue tratando como contraseña un campo que alguna vez fue type=password.
// Solo si el navegador no soporta ese CSS se pasan a contraseña (para que no se vean los números).
export function ocultarPines(raiz = document) {
  if (CSS.supports?.('-webkit-text-security', 'disc')) return;
  raiz.querySelectorAll('input.pin-oculto').forEach(i => { i.type = 'password'; });
}

// Un dueño autoriza con su PIN algo que el usuario actual no puede hacer solo (descuento por encima del tope,
// devolución). Devuelve el permiso de un solo uso de autorizar_dueno, o null si se cancela.
export function pedirAutorizacion(usuarios, mensaje) {
  return new Promise(listo => {
    const duenos = usuarios.filter(u => u.rol === 'admin');
    let token = null;
    const m = modal('Autorización del dueño', `<form class="form" id="f-aut"><p>${esc(mensaje)}</p>
      <label ${duenos.length === 1 ? 'hidden' : ''}>Dueño<select class="input" name="dueno">${duenos.map(u => `<option value="${u.id}">${esc(u.nombre)}</option>`).join('')}</select></label>
      <label>PIN ${duenos.length === 1 ? 'de ' + esc(duenos[0].nombre) : 'del dueño'}<input class="input pin pin-oculto" name="pin" type="text" spellcheck="false" inputmode="numeric" autocomplete="off" maxlength="8" required autofocus></label>
      <div class="fila fin"><button type="button" class="btn" data-cerrar>Cancelar</button><button class="btn primario">Autorizar</button></div></form>`,
      { alCerrar: () => listo(token) });
    ocultarPines(m.el);
    $('#f-aut', m.el).onsubmit = e => {
      e.preventDefault();
      const f = new FormData(e.target);
      correr(async () => {
        const r = await llamar('autorizar_dueno', { p_dueno_id: +f.get('dueno'), p_pin: f.get('pin') });
        if (r.error) { e.target.pin.value = ''; return aviso(r.error); }
        token = r.token; m.cerrar();
      });
    };
  });
}

export function confirmar(titulo, texto, boton = 'Aceptar') {
  return new Promise(res => {
    const m = modal(titulo, `<p>${esc(texto)}</p><div class="fila fin"><button class="btn" data-cerrar>Cancelar</button><button class="btn primario" id="si">${esc(boton)}</button></div>`,
      { alCerrar: () => res(false) });
    $('#si', m.el).onclick = () => { res(true); m.el.remove(); };
  });
}

// PDF (jsPDF): escribe un texto en x, y; si no entra en el ancho (por defecto, el de una hoja A4 con 14 mm de margen), sigue
// en el renglón de abajo en vez de salirse de la hoja (el nombre de un proveedor largo, los filtros, las notas).
// Devuelve cuánto se alargó (0 si entró en un renglón), para correr hacia abajo lo que va después.
export function textoPdf(doc, texto, x, y, ancho = 182) {
  const ls = doc.splitTextToSize(String(texto), ancho);
  doc.text(ls, x, y);
  return (ls.length - 1) * doc.getLineHeight() / doc.internal.scaleFactor;
}

// "Fiado" se ve como "Cuenta corriente". La forma de pago guardada sigue siendo 'Fiado' (en las ventas, la cola sin conexión,
// los recargos, las formas que se facturan y las promociones): todo lo que muestra una forma de pago pasa por acá.
export const formaVisible = f => f === 'Fiado' ? 'Cuenta corriente' : f;

// Una cantidad en bultos (mayoristas: el producto dice cuántas unidades trae el bulto): "2 bultos + 3", "1 bulto";
// vacío si el producto no tiene bulto o no llega a uno. El stock y las ventas siguen en unidades.
export function enBultos(n, bulto) {
  n = +n || 0; bulto = +bulto || 0;
  if (bulto < 2 || n < bulto) return '';
  const b = Math.floor(n / bulto), r = Math.round((n - b * bulto) * 1000) / 1000;
  return `${b} ${b === 1 ? 'bulto' : 'bultos'}${r ? ` + ${cant(r)}` : ''}`;
}
// El botón de bulto de un renglón: si todavía no llega a un bulto, lo completa (1 → 12: el producto entra con 1 unidad);
// si ya hay uno o más, suma otro
export const textoBotonBulto = (n, bulto) => +n < +bulto ? `→ 1 bulto (${bulto})` : `+ bulto de ${bulto}`;
export const sumarBulto = (n, bulto) => +n < +bulto ? +bulto : +n + +bulto;
// Lo que se escribe en una cantidad: "2b" (o "2 bultos") son 2 bultos y "2b+3" (o "2b 3"), 2 bultos y 3 sueltas, si el
// producto tiene bulto; si no, el número
export const cantidadConBultos = (texto, bulto) => {
  const m = /^\s*(\d+)\s*b[a-z]*\s*\+?\s*(\d+)?\s*$/i.exec(String(texto || ''));
  return m && +bulto >= 2 ? +m[1] * +bulto + (+m[2] || 0) : numero(texto);
};
