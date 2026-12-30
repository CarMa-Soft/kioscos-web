// Vender: escanear o buscar (con resultados mientras se escribe), armar la venta y cobrar desde el panel de la derecha.
// La cuenta (promociones, descuentos, recargos, dos medios de pago) es la misma que hace la base; la que vale es la de la base.
import { llamar } from './base.js';
import * as cat from './catalogo.js';
import { $, $$, esc, plata, cant, numero, aviso, correr, modal, confirmar, pedirAutorizacion, cargaSinGuardar, formaVisible, enBultos, cantidadConBultos, textoBotonBulto, sumarBulto } from './ui.js';
import { botonCamara } from './escaner.js';
import { formCliente, textoSaldo } from './clientes.js';
import { imprimir, ticketVenta } from './impresion.js';
import * as fe from './factura.js';
import * as control from './control_facturas.js';
import { abrirCaja } from './caja.js';
import { nuevoEncargo, verEncargos } from './encargos.js';
import { calcularPromos, sugerencias, textoPromo } from './promos.js';
import { delCatalogoGeneral, datosDelGeneral, textoContenido } from './catalogo_general.js';
import * as sc from './sinconexion.js';
import { cargarParaVender, elegirEnvasesVenta } from './envases.js';

// Íconos (trazos SVG, toman el color del texto)
const svg = d => `<svg viewBox="0 0 24 24" aria-hidden="true">${d}</svg>`;
const ICO = {
  lupa: svg('<circle cx="11" cy="11" r="6.5"/><path d="m20 20-4.2-4.2"/>'),
  mas: svg('<path d="M12 5v14M5 12h14"/>'),
  tacho: svg('<path d="M4 7h16M9 7V4.5h6V7M6.5 7l1 13h9l1-13M10 11v5M14 11v5"/>'),
  persona: svg('<circle cx="12" cy="8" r="3.6"/><path d="M5 20c.8-3.6 3.6-5.5 7-5.5s6.2 1.9 7 5.5"/>'),
  etiqueta: svg('<path d="M3.5 12.5V4.5h8l9 9-8 8z"/><circle cx="8" cy="9" r="1.3"/>'),
  abajo: svg('<path d="m6 9 6 6 6-6"/>'),
  billete: svg('<rect x="2.5" y="6" width="19" height="12" rx="2"/><circle cx="12" cy="12" r="2.6"/><path d="M6 9.5v5M18 9.5v5"/>'),
  tarjeta: svg('<rect x="2.5" y="5.5" width="19" height="13" rx="2"/><path d="M2.5 10h19M6.5 15h4"/>'),
  transfer: svg('<path d="M4 8h14l-3.5-3.5M20 16H6l3.5 3.5"/>'),
  celu: svg('<rect x="6.5" y="2.5" width="11" height="19" rx="2.2"/><path d="M11 18.5h2"/>'),
  libreta: svg('<rect x="5" y="3" width="14" height="18" rx="2"/><path d="M9 8h6M9 12h6M9 16h3"/>'),
  billetera: svg('<path d="M4 7.5V18a2 2 0 0 0 2 2h14V9H6a2 2 0 0 1-2-1.5zM4 7.5A2 2 0 0 1 6 5.5h11V9"/><circle cx="16" cy="14.5" r="1"/>'),
};
const icoForma = f => {
  const n = f.toLowerCase();
  if (n.startsWith('efectivo')) return ICO.billete;
  if (/d[eé]bito|cr[eé]dito|tarjeta/.test(n)) return ICO.tarjeta;
  if (/transf/.test(n)) return ICO.transfer;
  if (/mercado|qr|billetera|modo|ual[aá]|celu/.test(n)) return ICO.celu;
  if (n === 'fiado') return ICO.libreta;
  return ICO.billetera;
};
// Dibujo del código de barras de la venta vacía
const DIBUJO_VACIO = `<svg viewBox="0 0 120 70" aria-hidden="true">${[4, 10, 14, 22, 26, 34, 40, 44, 52, 58, 62, 70, 76, 80, 88, 94, 98, 106, 112]
  .map((x, k) => `<rect x="${x}" y="4" width="${k % 3 ? 2 : 4}" height="56" rx="1" fill="#d0d5dd"/>`).join('')}<rect class="v-laser" x="0" y="58" width="120" height="3" rx="1.5" fill="#0f7b45"/></svg>`;

// Sonido de error (código que no existe): dos tonos graves cortos, hechos con el navegador (sin archivos de audio)
let audio = null;
function sonidoError() {
  try {
    audio ??= new (window.AudioContext || window.webkitAudioContext)();
    if (audio.state === 'suspended') audio.resume();
    const t = audio.currentTime;
    [[0, 330], [0.17, 220]].forEach(([desde, hz]) => {
      const o = audio.createOscillator(), g = audio.createGain();
      o.type = 'square'; o.frequency.value = hz;
      g.gain.setValueAtTime(0.0001, t + desde);
      g.gain.exponentialRampToValueAtTime(0.18, t + desde + 0.01);
      g.gain.exponentialRampToValueAtTime(0.0001, t + desde + 0.15);
      o.connect(g).connect(audio.destination);
      o.start(t + desde); o.stop(t + desde + 0.16);
    });
  } catch { /* sin audio: queda solo el aviso en pantalla */ }
}

// Bip al agregar un producto (como el de la caja del súper). Cada PC elige si suena (localStorage 'vender-sonido'); el de error suena siempre.
const conSonido = () => { try { return localStorage.getItem('vender-sonido') !== 'no'; } catch { return true; } };
function bip() {
  if (!conSonido()) return;
  try {
    audio ??= new (window.AudioContext || window.webkitAudioContext)();
    if (audio.state === 'suspended') audio.resume();
    const t = audio.currentTime, o = audio.createOscillator(), g = audio.createGain();
    o.type = 'sine'; o.frequency.value = 1320;
    g.gain.setValueAtTime(0.0001, t); g.gain.exponentialRampToValueAtTime(0.12, t + 0.01); g.gain.exponentialRampToValueAtTime(0.0001, t + 0.09);
    o.connect(g).connect(audio.destination); o.start(t); o.stop(t + 0.1);
  } catch { /* sin audio */ }
}

// Venta registrada: un ✓ grande con el número, el total y el vuelto. Se va solo, con un clic o al seguir escaneando.
function ventaLista(r, vuelto, sinConexion = false) {
  document.querySelector('.v-listo')?.remove();
  const el = document.createElement('div');
  el.className = 'v-listo'; el.setAttribute('role', 'status');
  el.innerHTML = `<div class="v-listo-caja"><svg viewBox="0 0 52 52" class="v-listo-tilde" aria-hidden="true"><circle cx="26" cy="26" r="24"/><path d="M15 27l7 7 15-16"/></svg>
    <div class="v-listo-txt">${sinConexion ? 'Venta guardada <b>sin conexión</b>' : `Venta <b>#${r.numero}</b>`} · ${plata(r.total)}</div>
    ${sinConexion ? '<div class="v-listo-sc">Se sube sola cuando vuelva internet</div>' : ''}
    ${vuelto > 0.004 ? `<div class="v-listo-vuelto">Vuelto <b>${plata(vuelto)}</b></div>` : ''}</div>`;
  document.body.append(el);
  const cerrar = () => { el.classList.add('saliendo'); setTimeout(() => el.remove(), 200); document.removeEventListener('keydown', cerrar); };
  el.onclick = cerrar;
  setTimeout(() => document.addEventListener('keydown', cerrar), 300);   // la tecla que cobró no lo cierra
  setTimeout(cerrar, vuelto > 0.004 ? 4500 : 2200);
}

const r2 = n => Math.round((+n || 0) * 100) / 100;
const r3 = n => Math.round((+n || 0) * 1000) / 1000;

// La venta en curso sobrevive a cambiar de sección. 'clave' identifica el intento de cobro: si se corta internet
// y se vuelve a cobrar, la base reconoce la misma venta y no la registra dos veces.
// sinPromos: las promociones que el cajero quitó de esta venta
const vacia = () => ({ items: [], clave: crypto.randomUUID(), cliente: null, forma: 'Efectivo', dos: null, desc: '', descPct: true, pagaCon: '', sinPromos: [], factura: { estado: 'no', numero: '' } });   // el descuento arranca en %
let venta = vacia();
cargaSinGuardar(() => venta.items.length);

export async function pantallaVender(vista, ctx) {
  const conModulo = m => (ctx.negocio.modulos || []).includes(m);   // catálogo general y encargos: según el rubro
  // Sin internet, con la caja y las promociones de la última vez (sinconexion.js): se puede seguir cobrando
  let caja, promosHoy;
  const guardada = () => { const g = sc.cajaGuardada(); if (!g) throw new Error('Sin conexión a internet: para cobrar sin internet, la app se tiene que haber abierto antes con internet en este aparato'); sc.marcarSinConexion(); return g; };
  if (sc.estaSinConexion()) ({ caja, promos: promosHoy } = guardada());
  else {
    try {
      [caja, promosHoy] = await Promise.all([llamar('estado_caja'), llamar('promociones_vigentes').catch(() => sc.cajaGuardada()?.promos || [])]);
      sc.recordarCaja(caja, promosHoy); sc.hayConexion();
    } catch (e) { if (e.codigo !== 'red') throw e; ({ caja, promos: promosHoy } = guardada()); }
  }
  let promos = promosHoy;   // las de hoy (se vuelven a pedir si la base avisa que cambiaron)
  fe.preparar(ctx, () => { if (control.activo(ctx) && $('#cf-venta')) pintarPanel(); });   // factura electrónica: sin el módulo no hace nada, y no espera a internet
  control.preparar(ctx);
  let pedidoFactura = null;   // lo elegido en la ventana de cobro (null = ticket)
  cargarParaVender(ctx).catch(() => {});   // módulo envases: qué producto va en qué envase
  venta.sinPromos ??= [];
  const pct = f => f === 'Efectivo' ? 0 : +(caja.recargos?.[f] || 0);
  const formas = () => venta.cliente ? [...caja.formas_pago, 'Fiado'] : caja.formas_pago;
  if (!formas().includes(venta.forma)) venta.forma = 'Efectivo';

  vista.innerHTML = `
    ${caja.turno ? '' : '<p class="aviso mal v-cerrada"><span>La caja está cerrada: para cobrar hay que abrirla.</span> <button class="btn primario chico" id="abrir-caja">Abrir la caja</button></p>'}
    <div id="entregas"></div>
    <div class="v">
      <section class="v-izq">
        <div class="buscador">
          <label class="v-busca">${ICO.lupa}<input class="v-busca-input" id="escaner" placeholder="Escaneá el código o buscá por nombre…" autocomplete="off" autofocus>
            <span class="v-lector" id="lector"><i></i><span></span></span></label>
          <div id="resultados" class="resultados flotan" hidden></div>
        </div>
        <p class="v-tip">Tip: escribí <kbd>3*</kbd> antes del código para cargar 3 unidades${cat.productos().some(p => +p.bulto >= 2) ? ' (<kbd>2b*</kbd>: 2 bultos)' : ''} · <kbd>↓</kbd> y <kbd>Enter</kbd> elige de la lista; <kbd>Enter</kbd> solo, lo que no está cargado · clic en el precio para cambiarlo</p>
        <div id="accesos"></div>
        <div class="v-barra">
          <button class="v-btn" id="encargo" ${conModulo('encargos') ? '' : 'hidden'} title="Un cliente encarga algo sin pagarlo (o con seña)">📋 Encargo</button>
          <button class="v-btn peligro" id="vaciar">${ICO.tacho} Vaciar</button>
          <button class="v-btn" id="sonido" aria-pressed="${conSonido()}" title="Sonido al agregar un producto (en esta PC)">${conSonido() ? '🔊' : '🔇'}</button>
          <span class="v-atajos"><kbd>F2</kbd> cobrar <kbd>F1</kbd> efectivo <kbd>F3</kbd> cuenta corriente <kbd>Esc</kbd> limpiar</span>
        </div>
        <div id="sugerencias" class="v-sugerencias"></div>
        <div class="v-renglones" id="renglones"></div>
      </section>
      <aside class="v-der" id="panel"></aside>
    </div>`;
  const escaner = $('#escaner'), res = $('#resultados');
  // Volver al buscador después de tocar algo (forma de pago, quitar, cantidad…). En pantallas táctiles no: abriría el teclado
  // y subiría la pantalla hasta el buscador. Ahí se toca el buscador cuando se quiere cargar otro producto.
  const tactil = matchMedia('(pointer: coarse)');
  const enfocar = () => { if (!tactil.matches) escaner.focus(); };
  botonCamara(escaner, { envolver: false, describir: c => cat.porCodigoDeBarras(c)?.nombre });   // 📷 en el celular: cada código leído se agrega como con el lector
  // "Lector listo" cuando el cursor está en el buscador (ahí entra lo que manda el lector de códigos)
  const lector = listo => { $('#lector').classList.toggle('listo', listo); $('#lector span').textContent = listo ? 'Lector listo' : 'Clic acá para escanear'; };
  escaner.addEventListener('focus', () => lector(true));
  escaner.addEventListener('blur', () => lector(false));
  lector(document.activeElement === escaner);
  let sugeridos = [], marcado = 0;

  // ---------- Buscar y agregar ----------
  // Etiqueta de balanza (EAN-13): prefijo + PLU (hasta el dígito 7) + 5 dígitos de peso (gramos) o importe + verificador
  function leerBalanza(t) {
    const b = caja.balanza;
    if (!b?.activa || !/^\d{13}$/.test(t) || !t.startsWith(b.prefijo)) return null;
    const plu = String(parseInt(t.slice(b.prefijo.length, 7), 10)), valor = +t.slice(7, 12);
    const p = cat.porCodigoDeBalanza(plu);
    if (!p || !p.por_peso) return { error: `La etiqueta es de la balanza pero no hay ningún producto por kilo con código de balanza ${plu}` };
    if (b.tipo === 'peso') return { p, cantidad: r3(valor / 1000) };
    const imp = b.tipo === 'importe_centavos' ? valor / 100 : valor;
    if (!(p.precio > 0)) return { error: `${p.nombre} no tiene precio cargado` };
    return { p, cantidad: r3(imp / p.precio), importe: r2(imp) };
  }
  const separarCantidad = texto => {
    const b = texto.match(/^(\d*)\s*b\s*\*\s*(.+)$/i);   // b* = 1 bulto, 2b* = 2 bultos
    if (b) return [+b[1] || 1, b[2].trim(), true];
    const m = texto.match(/^(\d+(?:[.,]\d+)?)\s*\*\s*(.+)$/); return m ? [numero(m[1]), m[2].trim()] : [1, texto];
  };
  // en bultos: las unidades del bulto del producto (si no tiene bulto cargado, se avisa y van como unidades)
  const unidades = (p, n, enBultos) => {
    if (!enBultos || p.por_peso) return n;
    if (+p.bulto >= 2) return n * +p.bulto;
    aviso(`"${p.nombre}" no tiene cargadas las unidades por bulto (en Productos): se agregó como ${n === 1 ? 'una unidad' : n + ' unidades'}`, 'info');
    return n;
  };
  // Buscar por nombre: primero los productos del negocio; debajo, los del catálogo general que no tiene (pedidos a la base
  // con una pausa, desde 3 letras). Elegir uno del catálogo general abre el alta rápida con su código, nombre y precio de referencia.
  let esperaGeneral = null, pedidoGeneral = 0;
  escaner.oninput = () => {
    const [, texto] = separarCantidad(escaner.value.trim());
    clearTimeout(esperaGeneral);
    if (texto.length < 2 || /^\d{6,}$/.test(texto)) { res.hidden = true; sugeridos = []; return; }   // un código se agrega con Enter
    sugeridos = cat.buscar(texto, 12); marcado = -1;   // ninguno elegido: se elige con ↓ y Enter
    pintarSugeridos(texto);
    if (texto.length >= 3 && conModulo('catalogo_general')) esperaGeneral = setTimeout(async () => {
      const n = ++pedidoGeneral;
      let r = [];
      try { r = await llamar('catalogo_general_buscar', { p_texto: texto, p_limite: 8 }); } catch { return; }
      if (n !== pedidoGeneral || separarCantidad(escaner.value.trim())[1] !== texto) return;   // ya se escribió otra cosa
      const generales = r.filter(g => !g.ya).map(g => ({ _general: g }));
      if (!generales.length) return;
      sugeridos = [...sugeridos.filter(x => !x._general), ...generales];
      pintarSugeridos(texto);
    }, 400);
  };
  escaner.onkeydown = e => {
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      if (res.hidden || !sugeridos.length) return;
      e.preventDefault();
      const L = sugeridos.length;
      marcado = marcado < 0 ? (e.key === 'ArrowDown' ? 0 : L - 1) : (marcado + (e.key === 'ArrowDown' ? 1 : -1) + L) % L;
      return pintarSugeridos();
    }
    if (e.key === 'Escape') { escaner.value = ''; res.hidden = true; return; }
    if (e.key !== 'Enter') return;
    e.preventDefault();
    const [n, texto, enB] = separarCantidad(escaner.value.trim());
    if (!texto) return;
    const bal = leerBalanza(texto);
    if (bal?.error) { escaner.select(); sonidoError(); return aviso(bal.error); }
    if (bal) {
      escaner.value = ''; res.hidden = true;
      venta.items.push(nuevo = { producto_id: bal.p.id, nombre: bal.p.nombre, cantidad: bal.cantidad, precio: null, por_peso: true, etiqueta: bal.importe ?? null });
      bip(); pintar(); return escaner.focus();
    }
    // un código, o el que se eligió con las flechas; Enter sin elegir nada es "no está cargado"
    const p = cat.porCodigoDeBarras(texto) || (!res.hidden && marcado >= 0 && sugeridos[marcado]) || null;
    if (p?._general) return delGeneral(p._general, n > 0 ? n : 1);
    if (p) return agregar(p, unidades(p, n > 0 ? n : 1, enB));
    // no está: se ofrece crearlo con lo mínimo (queda "a revisar" en Productos) o venderlo como Varios. Arriba van los
    // parecidos, por si era uno de esos (así un Enter de costumbre no duplica el producto). Un código que no está, suena.
    const esCodigo = /^\d{6,}$/.test(texto);
    if (esCodigo) sonidoError();
    escaner.select(); res.hidden = true;
    altaRapida(texto, n > 0 ? n : 1, { parecidos: esCodigo ? [] : cat.buscar(texto, 5) });
  };
  function pintarSugeridos(texto) {
    res.hidden = false;
    const propios = sugeridos.filter(x => !x._general), k0 = propios.length;
    const fila = (p, k) => p._general
      ? `<button class="resultado cg-sug ${k === marcado ? 'marcado' : ''}" data-k="${k}" tabindex="-1"><span>${esc(p._general.nombre)}</span>
        <span class="muted">${esc([p._general.marca, textoContenido(p._general)].filter(Boolean).join(' · '))}</span><b class="muted">${+p._general.precio_ref ? `ref. ${plata(p._general.precio_ref)}` : ''}</b></button>`
      : `<button class="resultado ${k === marcado ? 'marcado' : ''}" data-k="${k}" tabindex="-1"><span>${esc(p.nombre)}</span>
        <span class="muted">${p.codigo ? esc(p.codigo) + ' · ' : ''}stock ${cant(p.stock)}</span><b>${plata(p.precio)}${p.por_peso ? '/kg' : ''}</b></button>`;
    res.innerHTML = (k0 ? propios.map(fila).join('') : `<button class="resultado v-agregar" data-alta tabindex="-1"><span>No hay productos con "<b>${esc(texto ?? escaner.value)}</b>".</span><span class="v-agregar-tecla">Apretá <kbd>Enter</kbd> para agregarlo</span></button>`)
      + (sugeridos.length > k0 ? `<p class="cg-sug-tit">📚 Del catálogo general (no los tenés cargados: elegí uno y ponele tu precio)</p>${sugeridos.slice(k0).map((p, i) => fila(p, k0 + i)).join('')}` : '');
    // "no está": tocarlo es lo mismo que Enter (abre el alta rápida)
    $$('[data-alta]', res).forEach(b => b.onmousedown = e => { e.preventDefault(); escaner.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true })); });
    $$('[data-k]', res).forEach(b => b.onmousedown = e => {
      e.preventDefault();
      const [n0, , enB] = separarCantidad(escaner.value.trim()), p = sugeridos[+b.dataset.k], n = n0 || 1;
      if (p._general) delGeneral(p._general, n); else agregar(p, unidades(p, n, enB));
    });
  }
  // Uno del catálogo general que el negocio no tiene: el alta rápida con su código (completa nombre, marca y contenido)
  function delGeneral(g, n = 1) {
    escaner.value = ''; res.hidden = true; sugeridos = [];
    altaRapida(g.codigo, n, { delCatalogo: true });
  }
  function agregar(p, n = 1) {
    escaner.value = ''; res.hidden = true; sugeridos = [];
    if (p.por_peso) return pedirPeso(p);
    if (!p.por_peso) n = Math.max(1, Math.round(n));
    const ya = venta.items.find(i => i.producto_id === p.id && i.precio == null && !i.encargo);
    if (ya) { ya.cantidad += n; nuevo = ya; } else venta.items.push(nuevo = { producto_id: p.id, nombre: p.nombre, cantidad: n, precio: null });
    bip(); pintar(); enfocar();
  }
  // Alta rápida desde la caja: nombre (opcional), código y precio. El producto queda "a revisar": el dueño completa
  // después en Productos el costo, la categoría y el stock real. La puede usar también el empleado.
  // Con "No crear el producto" se vende como Varios: descripción e importe, sin stock (lo que antes era el botón Varios).
  function altaRapida(texto, n = 1, { nombre = '', precio = '', delCatalogo = false, parecidos = [] } = {}) {
    const esCodigo = /^\d{6,}$/.test(texto);
    // un código leído: puede ser de un producto que ya está (cambió el envase). Se lo busca y se le agrega este código
    // (agregar_codigo_caja: también el empleado). Necesita internet.
    const aOtro = esCodigo && !delCatalogo && !sc.estaSinConexion();
    const m = modal('No está cargado', `<form class="form" id="f-alta-caja">
      <p>${delCatalogo ? 'Está en el catálogo general pero no en tus productos.' : texto ? (esCodigo ? `No hay ningún producto con el código <b>${esc(texto)}</b>.` : parecidos.length ? `Buscaste "<b>${esc(texto)}</b>" sin elegir ninguno de la lista.` : `No hay productos con "<b>${esc(texto)}</b>".`) : ''}
        ${parecidos.length || aOtro ? '' : 'Crealo acá con lo mínimo y se agrega a la venta.'}</p>
      ${aOtro ? `<div class="alta-otro-codigo"><p class="chico"><b>¿Ya lo tenés cargado con otro código?</b> (por ejemplo, cambió el envase) Buscalo y se le agrega este código.</p>
        <div class="buscador"><input class="input" id="ac-buscar" placeholder="Buscá el producto por nombre…" autocomplete="off"><div class="resultados" id="ac-res" hidden></div></div>
        <p class="chico"><b>Si es nuevo,</b> crealo acá con lo mínimo y se agrega a la venta.</p></div>` : ''}
      ${parecidos.length ? `<div class="alta-parecidos"><p class="chico"><b>¿Es alguno de estos?</b> Tocalo y se agrega.</p>${parecidos.map((p, k) => `<button type="button" class="resultado" data-parecido="${k}">
        <span>${esc(p.nombre)}</span><span class="muted">stock ${cant(p.stock)}</span><b>${plata(p.precio)}${p.por_peso ? '/kg' : ''}</b></button>`).join('')}
        <p class="chico"><b>Si no es ninguno,</b> crealo acá con lo mínimo y se agrega a la venta.</p></div>` : ''}
      <label>Nombre <span class="muted">(si lo dejás vacío, se completa después)</span><input class="input" name="nombre" maxlength="120" value="${esc(nombre || (esCodigo ? '' : texto))}" autocomplete="off"></label>
      <div class="fila"><label class="crece">Código de barras<input class="input mono" name="codigo" maxlength="40" value="${esCodigo ? esc(texto) : ''}" autocomplete="off"></label>
        <label class="crece">Precio<input class="input" name="precio" inputmode="decimal" autocomplete="off" required value="${esc(precio)}"></label></div>
      <p class="muted chico cg-ayuda" id="alta-general" hidden></p>
      ${delCatalogo ? '' : '<label class="check alta-varios"><input type="checkbox" name="varios"><span>No crear el producto: venderlo como <b>Varios</b><br><span class="muted chico">Para algo que no va al catálogo, como una fotocopia o una seña.</span></span></label>'}
      <p class="muted chico" id="alta-nota">Queda <b>a revisar</b> en Productos, para completar el costo, la categoría y el stock.</p>
      <div class="fila fin"><button type="button" class="btn" data-cerrar>Cancelar</button><button class="btn primario" id="alta-ok">Crear y agregar</button></div></form>`,
      { alCerrar: () => enfocar() });
    const f = $('#f-alta-caja', m.el);
    (aOtro ? $('#ac-buscar', m.el) : esCodigo || !texto ? f.elements.nombre : f.elements.precio).focus();
    if (aOtro) {
      const inp = $('#ac-buscar', m.el), res = $('#ac-res', m.el);
      let lista = [], k = 0;
      const pintarLista = () => {
        res.hidden = !inp.value.trim();
        res.innerHTML = lista.map((p, i) => `<button type="button" class="resultado ${i === k ? 'marcado' : ''}" data-ac="${i}" tabindex="-1"><span>${esc(p.nombre)}</span>
          <span class="muted mono">${esc(cat.codigosDe(p).join(' · '))}</span><b>${plata(p.precio)}${p.por_peso ? '/kg' : ''}</b></button>`).join('')
          || '<p class="muted sin">No hay productos con ese nombre: si es nuevo, crealo abajo.</p>';
        $$('[data-ac]', res).forEach(b => b.onmousedown = e => { e.preventDefault(); elegir(lista[+b.dataset.ac]); });
      };
      const elegir = p => correr(async () => {
        if (!await confirmar('Agregar código', `¿Agregar el código ${texto} a "${p.nombre}"? Desde ahora los dos códigos encuentran ese producto.`, 'Agregar')) return inp.focus();
        const r = await llamar('agregar_codigo_caja', { p_producto_id: p.id, p_codigo: texto });
        await cat.actualizar().catch(() => {});
        m.cerrar();
        agregar(cat.producto(p.id) || { ...p, ...r }, n);
        aviso(`Código agregado a "${p.nombre}"`, 'ok');
      });
      inp.oninput = () => { lista = inp.value.trim() ? cat.buscar(inp.value, 8) : []; k = 0; pintarLista(); };
      inp.onkeydown = e => {
        if ((e.key === 'ArrowDown' || e.key === 'ArrowUp') && lista.length) { e.preventDefault(); k = (k + (e.key === 'ArrowDown' ? 1 : -1) + lista.length) % lista.length; pintarLista(); }
        else if (e.key === 'Enter') { e.preventDefault(); if (lista[k]) elegir(lista[k]); else f.elements.nombre.focus(); }
      };
    }
    $$('[data-parecido]', m.el).forEach(b => b.onclick = () => { m.cerrar(); agregar(parecidos[+b.dataset.parecido], n); });
    const comoVarios = () => f.elements.varios?.checked;
    if (f.elements.varios) f.elements.varios.onchange = () => {   // Varios: sin código ni "a revisar"
      f.elements.codigo.closest('label').hidden = comoVarios();
      $('#alta-nota', m.el).innerHTML = comoVarios() ? 'No pasa por el stock ni por las estadísticas de productos.' : 'Queda <b>a revisar</b> en Productos, para completar el costo, la categoría y el stock.';
      $('#alta-ok', m.el).textContent = comoVarios() ? 'Agregar' : 'Crear y agregar';
    };
    // un código que está en el catálogo general: el nombre ya viene (y la marca y el contenido); falta solo el precio
    let general = null;
    if (esCodigo) delCatalogoGeneral(texto, g => {
      general = g;
      if (!f.elements.nombre.value.trim()) f.elements.nombre.value = g.nombre;
      const ay = $('#alta-general', m.el); ay.hidden = false;
      ay.innerHTML = `📚 Del catálogo general${[g.marca, textoContenido(g)].filter(Boolean).length ? ` (${esc([g.marca, textoContenido(g)].filter(Boolean).join(' · '))})` : ''}${+g.precio_ref ? ` · precio de referencia en las cadenas: <b>${plata(g.precio_ref)}</b>` : ''}`;
      setTimeout(() => { if (!aOtro && (!document.activeElement || document.activeElement === f.elements.nombre || document.activeElement === document.body)) f.elements.precio.focus(); }, 60);   // después del foco de la ventana
    });
    f.onsubmit = e => {
      e.preventDefault();
      const precioN = numero(f.elements.precio.value);
      if (!(precioN > 0)) { f.elements.precio.focus(); return aviso('Poné el precio'); }
      if (comoVarios()) {
        const cantN = Math.max(1, Math.round(n)), desc = f.elements.nombre.value.trim() || 'Varios';
        venta.items.push(nuevo = { producto_id: null, nombre: cantN > 1 ? `${cantN} x ${desc}` : desc, cantidad: 1, importe: r2(cantN * precioN) });
        m.cerrar(); bip(); pintar(); return enfocar();
      }
      const datos = { nombre: f.elements.nombre.value.trim(), codigo: f.elements.codigo.value.trim(), precio: r2(precioN),
        ...(general && f.elements.codigo.value.trim() === texto ? datosDelGeneral(general) : {}) };   // si no cambiaron el código
      // sin internet: va a la venta como producto nuevo y se crea cuando se sube (sinconexion.js)
      const sinInternet = () => {
        const ya = datos.codigo && cat.porCodigoDeBarras(datos.codigo);
        m.cerrar();
        if (ya) return agregar(ya, n);
        const cantN = Math.max(1, Math.round(n));
        venta.items.push(nuevo = { producto_id: null, nombre: datos.nombre || (datos.codigo ? 'Producto ' + datos.codigo : 'Producto sin nombre'), cantidad: 1,
          importe: r2(cantN * datos.precio), nuevo: { ...datos, cantidad: cantN } });
        bip(); pintar(); enfocar();
        aviso('Sin internet: el producto se crea (a revisar) cuando se suba la venta', 'info');
      };
      if (sc.estaSinConexion()) return sinInternet();
      correr(async () => {
        let p;
        try { p = await llamar('alta_desde_caja', { p: datos }); } catch (err) {
          if (err.codigo !== 'red') throw err;
          sc.marcarSinConexion(); return sinInternet();
        }
        await cat.actualizar().catch(() => {});
        m.cerrar();
        agregar(cat.producto(p.id) || p, n);
        aviso(`"${p.nombre}" quedó creado: completalo después en Productos → A revisar`, 'ok');
      });
    };
  }
  function pedirPeso(p) {
    const m = modal(`${p.nombre} — ${plata(p.precio)}/kg`, `<form class="form" id="f-peso"><label>Kilos<input class="input grande" name="kg" inputmode="decimal" autocomplete="off" required autofocus></label>
      <div class="fila fin"><button type="button" class="btn" data-cerrar>Cancelar</button><button class="btn primario">Agregar</button></div></form>`,
      { alCerrar: () => enfocar() });
    $('#f-peso', m.el).onsubmit = e => {
      e.preventDefault();
      const kg = numero(new FormData(e.target).get('kg'));
      if (!(kg > 0)) return aviso('Poné los kilos');
      venta.items.push({ producto_id: p.id, nombre: p.nombre, cantidad: r3(kg), precio: null, por_peso: true });
      m.cerrar(); pintar();
    };
  }
  // Precio de un renglón solo para esta venta: un precio, o "10%" de descuento sobre el de lista
  function cambiarPrecio(i) {
    const lista = cat.producto(i.producto_id)?.precio ?? 0;
    const m = modal('Precio para esta venta', `<form class="form" id="f-precio"><p class="muted">${esc(i.nombre)} — no cambia el precio del producto (lista ${plata(lista)}).</p>
      <label>Precio${i.por_peso ? ' por kilo' : ''}, o descuento en %<input class="input grande" name="precio" value="${i.precio ?? lista}" autocomplete="off" autofocus></label>
      <p class="muted chico">Ej: <span class="mono">10%</span> = ${plata(lista * 0.9)}</p>
      <div class="fila fin"><button type="button" class="btn izq" id="lista">Volver al de lista</button><button type="button" class="btn" data-cerrar>Cancelar</button><button class="btn primario">Aplicar</button></div></form>`,
      { alCerrar: () => enfocar() });
    setTimeout(() => $('[name=precio]', m.el).select(), 40);
    $('#lista', m.el).onclick = () => { i.precio = null; m.cerrar(); pintar(); };
    $('#f-precio', m.el).onsubmit = e => {
      e.preventDefault();
      const txt = new FormData(e.target).get('precio').trim();
      let v;
      if (/%$/.test(txt)) {
        const p = numero(txt.slice(0, -1));
        if (!(p > 0 && p <= 100)) return aviso('El porcentaje tiene que ser entre 1 y 100');
        v = lista * (1 - p / 100);
      } else v = numero(txt);
      if (!(v >= 0)) return aviso('Precio inválido');
      i.precio = r2(v) === r2(lista) ? null : r2(v);
      i.etiqueta = null;   // con otro precio ya no vale el importe de la etiqueta
      m.cerrar(); pintar();
    };
  }

  // ---------- La cuenta ----------
  const precioDe = i => i.precio ?? cat.producto(i.producto_id)?.precio ?? 0;
  // con etiqueta de balanza que trae el importe, vale ese importe (la base controla que coincida con kilos × precio)
  const importe = i => i.producto_id ? (i.etiqueta != null ? i.etiqueta : r2(i.cantidad * precioDe(i))) : i.importe;
  // Promociones: entran los renglones de productos por unidad a precio de lista (k = posición en la venta, desde 1)
  const lineasPromo = () => venta.items.map((i, k) => ({ i, k: k + 1 })).filter(({ i }) => i.producto_id && !i.por_peso && i.precio == null && cat.producto(i.producto_id))
    .map(({ i, k }) => ({ k, producto_id: i.producto_id, cantidad: +i.cantidad, precio: +cat.producto(i.producto_id).precio }));
  // lo que descuenta la promoción en cada renglón (índice de venta.items → { descuento, nombre, promocion_id })
  const promoDe = (aplicadas, k) => aplicadas.find(a => a.k === k + 1 && a.descuento > 0);
  const lineaPago = (forma, base) => { const p = pct(forma), rec = p ? Math.round(base * p / 100) : 0; return { forma, base: r2(base), recargo: rec, monto: r2(base + rec) }; };
  // Las promociones dependen de las formas de pago, y lo que va a cada forma, del total: se calcula con las formas elegidas
  // y, si con dos medios alguno queda en 0 (la base no lo cuenta), otra vez sin ese.
  function totales() {
    const elegidas = venta.dos ? [venta.dos.forma1, venta.dos.forma2] : [venta.forma];
    let t = cuenta(elegidas);
    const usadas = [...new Set(t.pagos.filter(p => p.base > 0).map(p => p.forma))];
    if (usadas.length !== new Set(elegidas).size) t = cuenta(usadas);
    return t;
  }
  function cuenta(formasPromo) {
    const aplicadas = venta.items.length ? calcularPromos(promos, lineasPromo(), formasPromo, venta.sinPromos) : [];
    const promo = r2(aplicadas.reduce((s, a) => s + a.descuento, 0));
    const subtotal = r2(venta.items.reduce((s, i) => s + importe(i), 0) - promo);
    const dv = Math.max(0, numero(venta.desc) || 0);
    const descuento = venta.descPct ? r2(subtotal * Math.min(dv, 100) / 100) : Math.min(r2(dv), subtotal);
    const base = r2(subtotal - descuento);
    const sena = Math.min(r2(venta.items.reduce((s, i, k) => s + (i.encargo ? Math.min(+i.encargo.sena, importe(i) - (promoDe(aplicadas, k)?.descuento || 0)) : 0), 0)), base);   // ya pagada al encargar
    const resto = r2(base - sena);
    let pagos;
    if (!venta.dos) pagos = [lineaPago(venta.forma, resto)];
    else {
      // lo que se escribe en el primero es lo que el cliente paga con ese medio (con su recargo); el resto va al segundo
      const m1 = Math.max(0, numero(venta.dos.monto1) || 0);
      const b1 = Math.min(resto, r2(m1 / (1 + pct(venta.dos.forma1) / 100)));
      pagos = [lineaPago(venta.dos.forma1, b1), lineaPago(venta.dos.forma2, r2(resto - b1))];
    }
    const recargo = r2(pagos.reduce((s, p) => s + p.recargo, 0));
    return { subtotal, descuento, base, sena, pagos, recargo, total: r2(resto + recargo), promo, aplicadas };
  }

  // ---------- Accesos rápidos ----------
  // Los productos con "Botón rápido en Vender" (favorito), en orden alfabético. Los primeros 9 se cargan con Alt + número.
  const accesos = () => cat.productos().filter(p => p.favorito && p.activo !== false).sort((a, b) => a.nombre.localeCompare(b.nombre, 'es'));
  function pintarAccesos() {
    const lista = accesos(), cont = $('#accesos');
    cont.innerHTML = lista.length ? `<div class="v-accesos-tit"><span>Accesos rápidos</span><span>Alt + número</span></div>
      <div class="v-accesos">${lista.map((p, k) => `<button class="v-acceso" data-acceso="${p.id}" title="${esc(p.nombre)}${k < 9 ? ` (Alt + ${k + 1})` : ''}">
        <span class="v-inicial">${esc(p.nombre.trim().charAt(0).toUpperCase())}</span>
        <span class="v-acceso-txt"><b>${esc(p.nombre)}</b><small>${plata(p.precio)}${p.por_peso ? '/kg' : ''}</small></span>
        ${k < 9 ? `<kbd>${k + 1}</kbd>` : ''}</button>`).join('')}</div>` : '';
    $$('[data-acceso]', cont).forEach(b => b.onclick = () => { const p = cat.producto(+b.dataset.acceso); if (p) agregar(p); });
  }
  function accesoRapido(e) {
    if (!e.altKey || e.ctrlKey || e.metaKey || document.querySelector('.modal-fondo')) return false;
    const n = /^(?:Digit|Numpad)([1-9])$/.exec(e.code)?.[1];
    if (!n) return false;
    e.preventDefault();
    const p = accesos()[n - 1];
    if (p) agregar(p);
    return true;
  }

  // ---------- Pintar ----------
  let nuevo = null;   // el renglón recién agregado (o sumado): destella una vez
  function pintar() {
    pintarAccesos();
    const t = $('#renglones');
    const { aplicadas } = totales();
    // cuánto se lleva de cada producto en toda la venta, para avisar en el renglón si es más de lo que hay en stock
    const lleva = {};
    venta.items.forEach(i => { if (i.producto_id) lleva[i.producto_id] = (lleva[i.producto_id] || 0) + +i.cantidad; });
    t.innerHTML = venta.items.length ? `<div class="v-lista"><div class="v-fila v-enc"><span>Producto</span><span class="v-der-txt">Cantidad</span><span class="v-der-txt v-precio">Precio</span><span class="v-der-txt">Importe</span><span></span></div>
      ${venta.items.map((i, k) => { const p = i.producto_id && cat.producto(i.producto_id);
        const falta = p && lleva[p.id] > +p.stock + 0.0005;
        return `<div class="v-fila v-item">
        <div class="v-nom"><b title="${esc(i.nombre)}">${esc(i.nombre)}</b><small>${i.producto_id && !p ? '<span class="mal">ya no está en el catálogo</span>'
          : i.encargo ? `📋 Encargo #${i.encargo.numero} de ${esc(i.encargo.a_nombre)}${+i.encargo.sena ? ` · seña ${plata(i.encargo.sena)}` : ''}`
          : !i.producto_id ? (i.nuevo ? `Producto nuevo${i.nuevo.cantidad > 1 ? ` · ${i.nuevo.cantidad} x ${plata(i.nuevo.precio)}` : ''} · se crea al subir` : 'Varios · precio libre') : i.por_peso ? (i.etiqueta != null ? 'Etiqueta de balanza' : 'Por kilo') : esc(p?.codigo || '')}</small>${falta
          ? `<span class="v-sin-stock" title="Se lleva más de lo que hay: al cobrar se puede dejar para entregar después">Stock en sistema: ${cant(Math.max(0, +p.stock))}${p.por_peso ? ' kg' : ''}</span>` : ''}${p?.bulto && !i.por_peso ? `<span class="v-bulto"><button class="link" data-bulto="${k}" tabindex="-1" title="Bulto de ${p.bulto} unidades. También: b* o 2b* antes del código, o 2b en la cantidad">${textoBotonBulto(i.cantidad, p.bulto)}</button>${enBultos(i.cantidad, p.bulto) ? ` · ${enBultos(i.cantidad, p.bulto)}` : ''}</span>` : ''}${(pr => pr
          ? `<span class="v-promo" title="Promoción aplicada: ${esc(pr.nombre)}"><span>🎁 ${esc(pr.nombre)} −${plata(pr.descuento)}</span><button data-sin-promo="${pr.promocion_id}" title="Quitar la promoción de esta venta" tabindex="-1">×</button></span>` : '')(promoDe(aplicadas, k))}</div>
        ${!i.producto_id ? '<span class="v-der-txt">1</span>' : i.por_peso
          ? `<input class="v-kg" data-cant="${k}" value="${cant(i.cantidad)}" inputmode="decimal" title="Kilos">`
          : `<span class="v-paso"><button data-menos="${k}" title="Uno menos" tabindex="-1">−</button><input data-cant="${k}" value="${cant(i.cantidad)}" inputmode="decimal" title="Cantidad"><button data-mas="${k}" title="Uno más" tabindex="-1">+</button></span>`}
        <div class="v-der-txt v-precio">${i.producto_id ? `<button class="link" data-precio="${k}" title="Cambiar el precio para esta venta">${plata(precioDe(i))}${i.por_peso ? '/kg' : ''}</button>${i.precio != null && p ? `<s>${plata(p.precio)}</s>` : ''}` : ''}</div>
        <div class="v-der-txt v-imp">${(pr => pr ? `${plata(importe(i) - pr.descuento)}<s>${plata(importe(i))}</s>` : plata(importe(i)))(promoDe(aplicadas, k))}</div>
        <button class="v-quitar" data-quitar="${k}" title="Quitar">×</button></div>`; }).reverse().join('')}</div>`   /* el último que se agrega va arriba (en la venta y el ticket quedan en el orden en que se cargaron) */
      : `<div class="v-vacio">${DIBUJO_VACIO}<b>Escaneá un producto para empezar</b><span>o buscalo por nombre en la barra de arriba</span></div>`;
    $$('[data-quitar]', t).forEach(b => b.onclick = () => { venta.items.splice(+b.dataset.quitar, 1); pintar(); enfocar(); });
    $$('[data-sin-promo]', t).forEach(b => b.onclick = () => { venta.sinPromos.push(+b.dataset.sinPromo); pintar(); enfocar(); });
    pintarSugerencias(aplicadas);
    const kNuevo = venta.items.indexOf(nuevo); nuevo = null;
    if (kNuevo >= 0) { const fila = $$('.v-item', t)[kNuevo]; fila?.classList.add('v-nuevo'); fila?.scrollIntoView({ block: 'nearest' }); }
    $$('[data-precio]', t).forEach(b => b.onclick = () => cambiarPrecio(venta.items[+b.dataset.precio]));
    // − y +: de a una unidad; en 0 se saca el renglón
    $$('[data-mas],[data-menos]', t).forEach(b => b.onclick = () => {
      const k = +(b.dataset.mas ?? b.dataset.menos), i = venta.items[k];
      i.cantidad += b.dataset.mas != null ? 1 : -1;
      if (i.cantidad <= 0) venta.items.splice(k, 1);
      pintar(); enfocar();
    });
    $$('[data-bulto]', t).forEach(b => b.onclick = () => {
      const i = venta.items[+b.dataset.bulto], p = cat.producto(i.producto_id);
      if (p?.bulto) i.cantidad = sumarBulto(i.cantidad, p.bulto);
      pintar(); enfocar();
    });
    $$('[data-cant]', t).forEach(inp => {
      inp.onfocus = () => inp.select();
      inp.onchange = () => {
        const i = venta.items[+inp.dataset.cant], n = i.por_peso ? numero(inp.value) : cantidadConBultos(inp.value, cat.producto(i.producto_id)?.bulto);
        if (!(n > 0)) { venta.items.splice(+inp.dataset.cant, 1); return pintar(); }
        i.cantidad = i.por_peso ? r3(n) : Math.round(n);
        i.etiqueta = null;   // cambiaron los kilos: el importe sale de kilos × precio
        pintar();
      };
      inp.onkeydown = e => { if (e.key === 'Enter') { e.preventDefault(); inp.blur(); enfocar(); } };
    });
    pintarPanel();
  }

  function pintarPanel() {
    const tt = totales(), c = venta.cliente, fs = formas(), d = venta.dos;
    const efectivo = tt.pagos.filter(p => p.forma === 'Efectivo').reduce((s, p) => s + p.monto, 0);
    const opciones = sel => fs.map(f => `<option value="${esc(f)}" ${f === sel ? 'selected' : ''}>${esc(formaVisible(f))}${pct(f) ? ` (+${pct(f)}%)` : ''}</option>`).join('');
    const enfocado = document.activeElement?.id;
    const unidades = venta.items.reduce((s, i) => s + (i.producto_id && !i.por_peso ? i.cantidad : 1), 0);
    // Cuenta corriente (la forma 'Fiado') se muestra siempre: sin cliente elegido, al tocarlo se pide el cliente
    const botones = [...caja.formas_pago, 'Fiado'];
    $('#panel').innerHTML = `
      <div class="v-total">
        <div class="v-total-top"><span>Total a cobrar</span><span>${unidades ? `${cant(unidades)} artículo${unidades === 1 ? '' : 's'}` : 'Sin artículos'}</span></div>
        <div class="v-total-num">${plata(tt.total)}</div>
        ${tt.promo || tt.descuento || tt.recargo || tt.sena ? `<div class="v-cuenta"><div><span>Subtotal</span><span>${plata(tt.subtotal + tt.promo)}</span></div>
          ${tt.promo ? `<div class="ok"><span>Promociones</span><span>−${plata(tt.promo)}</span></div>` : ''}
          ${tt.descuento ? `<div class="ok"><span>Descuento</span><span>−${plata(tt.descuento)}</span></div>` : ''}
          ${tt.sena ? `<div class="ok"><span>Seña ya pagada</span><span>−${plata(tt.sena)}</span></div>` : ''}
          ${tt.pagos.filter(p => p.recargo).map(p => `<div><span>Recargo ${esc(formaVisible(p.forma))} ${pct(p.forma)}%</span><span>+${plata(p.recargo)}</span></div>`).join('')}</div>` : ''}
      </div>
      <div class="v-cuerpo">
        <div class="v-sec"><b>Forma de pago</b>${d ? '<button class="v-link" id="uno">Un solo medio</button>' : '<button class="v-link" id="dos">+ Dos medios</button>'}</div>
        ${d ? `<div class="dos-medios">
            <label>1. <select class="input" id="f1">${opciones(d.forma1)}</select><input class="input" id="m1" inputmode="decimal" placeholder="¿Cuánto paga?" value="${esc(d.monto1)}"></label>
            <label>2. <select class="input" id="f2">${opciones(d.forma2)}</select><span class="resto">${plata(tt.pagos[1].monto)}</span></label>
            <p class="muted chico">En el primero poné cuánto paga con ese medio; el resto va solo al segundo.</p></div>`
          : `<div class="v-formas">${botones.map(f => `<button class="v-forma ${f === venta.forma ? 'elegida' : ''}" data-forma="${esc(f)}">${icoForma(f)}<span>${esc(formaVisible(f))}</span>${pct(f) ? `<small>+${pct(f)}%</small>` : ''}${f === 'Efectivo' ? '<kbd>F1</kbd>' : f === 'Fiado' ? '<kbd>F3</kbd>' : ''}</button>`).join('')}</div>`}
        <div class="v-opciones">
          <div class="v-opc"><span class="v-opc-etq">${ICO.persona} Cliente</span>
            <button class="v-campo" id="elegir-cliente" title="Elegir cliente"><span>${c ? esc(c.nombre) : 'Consumidor final'}</span>${c ? `<small class="${+c.saldo > 0.004 ? 'mal' : ''}">${textoSaldo(c.saldo)}</small>` : ''}${ICO.abajo}</button>
            ${c ? '<button class="v-icono" id="quitar-cliente" title="Volver a consumidor final">×</button>' : '<button class="v-icono" id="nuevo-cliente" title="Nuevo cliente">+</button>'}</div>
          <div class="v-opc"><span class="v-opc-etq" ${descDelCliente() ? `title="El descuento fijo de ${esc(c.nombre)}"` : ''}>${ICO.etiqueta} Descuento${descDelCliente() ? ' <small class="ok">del cliente</small>' : ''}</span>
            <input class="v-campo" id="desc" inputmode="decimal" placeholder="0" value="${esc(venta.desc)}">
            <span class="v-seg"><button class="${venta.descPct ? '' : 'elegido'}" data-modo="$">$</button><button class="${venta.descPct ? 'elegido' : ''}" data-modo="%">%</button></span></div>
        </div>
        ${efectivo > 0 ? `<div class="v-paga"><div><b>Paga con</b> <span class="muted chico">(efectivo: ${plata(efectivo)})</span></div>
          <input class="v-campo" id="paga-con" inputmode="decimal" placeholder="Monto que entrega" value="${esc(venta.pagaCon)}">
          <div class="billetes">${[1000, 2000, 10000, 20000].filter(b => b >= efectivo / 20).slice(0, 4).map(b => `<button class="btn chico" data-billete="${b}">${plata(b).replace(/,00$/, '')}</button>`).join('')}</div>
          <p class="v-vuelto">${(() => { const pc = numero(venta.pagaCon); return pc > 0 ? (pc >= efectivo ? `Vuelto: ${plata(pc - efectivo)}` : `<span class="mal">Faltan ${plata(efectivo - pc)}</span>`) : ''; })()}</p></div>` : ''}
        ${control.activo(ctx) ? '<div class="v-sec"><b>Factura</b></div><div id="cf-venta"></div>' : ''}
        <button class="v-cobrar" id="cobrar" ${venta.items.length ? '' : 'disabled'}><span>Cobrar${venta.items.length ? ' ' + plata(tt.total) : ''}</span><kbd>F2</kbd></button>
        <p class="v-turno">Turno: ${caja.turno ? esc(caja.turno.usuario) : 'cerrado'}</p>
      </div>`;
    // eventos del panel
    if ($('#cf-venta')) {
      if (venta.factura.estado === 'arca' && !fe.activa(ctx)) venta.factura.estado = 'pendiente';
      control.elegirEstado($('#cf-venta'), venta.factura, { arca: fe.activa(ctx), alCambiar: x => { if (x.estado !== 'emitida') enfocar(); } });
    }
    $('#elegir-cliente').onclick = () => elegirCliente();
    if (c) $('#quitar-cliente').onclick = () => { ponerCliente(null); if (!formas().includes(venta.forma)) venta.forma = 'Efectivo'; if (d && (d.forma1 === 'Fiado' || d.forma2 === 'Fiado')) venta.dos = null; pintar(); enfocar(); };
    else $('#nuevo-cliente').onclick = () => formCliente(null, false, nuevo => { ponerCliente(nuevo); pintar(); });
    $$('[data-forma]').forEach(b => b.onclick = () => {
      if (b.dataset.forma === 'Fiado' && !venta.cliente) return elegirCliente(() => { venta.forma = 'Fiado'; });
      venta.forma = b.dataset.forma; pintar(); enfocar();   // pintar: las promociones pueden depender de la forma de pago
    });
    if ($('#dos')) $('#dos').onclick = () => { venta.dos = { forma1: 'Efectivo', monto1: '', forma2: fs.find(f => f !== 'Efectivo') || 'Efectivo' }; pintar(); $('#m1').focus(); };
    if ($('#uno')) $('#uno').onclick = () => { venta.dos = null; pintar(); };
    if (d) {
      $('#f1').onchange = e => { d.forma1 = e.target.value; pintar(); };
      $('#f2').onchange = e => { d.forma2 = e.target.value; pintar(); };
      $('#m1').oninput = e => { d.monto1 = e.target.value; refrescar('m1'); };
    }
    $('#desc').oninput = e => { venta.desc = e.target.value; refrescar('desc'); };
    $$('[data-modo]').forEach(b => b.onclick = () => { venta.descPct = b.dataset.modo === '%'; pintarPanel(); });
    if ($('#paga-con')) $('#paga-con').oninput = e => { venta.pagaCon = e.target.value; refrescar('paga-con'); };
    $$('[data-billete]').forEach(b => b.onclick = () => { venta.pagaCon = b.dataset.billete; pintarPanel(); });
    $('#cobrar').onclick = () => cobrar();
    if (enfocado && $('#' + enfocado) && $('#panel').contains($('#' + enfocado))) { const el = $('#' + enfocado); el.focus(); el.setSelectionRange?.(el.value.length, el.value.length); }
  }
  // Al escribir en un campo del panel se redibuja el panel conservando el cursor en ese campo
  const refrescar = id => { pintarPanel(); const el = $('#' + id); if (el) { el.focus(); el.setSelectionRange?.(el.value.length, el.value.length); } };

  // Sugerencias de promociones: las que están por completarse, las que no valen con la forma de pago elegida y las quitadas
  function pintarSugerencias(aplicadas) {
    const cont = $('#sugerencias');
    const formasV = [...new Set(totales().pagos.filter(p => p.base > 0).map(p => p.forma))];
    const lista = venta.items.length ? sugerencias(promos, lineasPromo(), formasV, aplicadas, venta.sinPromos).slice(0, 4) : [];
    cont.innerHTML = lista.map(s => `<div class="v-sugerencia ${s.quitada ? 'quitada' : ''}"><span>🎁 ${esc(s.texto)}</span>${s.quitada
      ? `<button class="btn chico" data-volver-promo="${s.promo.id}">Volver a aplicarla</button>` : ''}</div>`).join('');
    $$('[data-volver-promo]', cont).forEach(b => b.onclick = () => { venta.sinPromos = venta.sinPromos.filter(id => id !== +b.dataset.volverPromo); pintar(); enfocar(); });
  }

  // ---------- Cliente ----------
  // Elegir o sacar el cliente. Si tiene descuento fijo (mayoristas), se pone solo como descuento en %; si se cambia de
  // cliente o se saca, el descuento que había puesto el anterior se va.
  function ponerCliente(c) {
    const antes = +venta.cliente?.descuento || 0, ahora = +c?.descuento || 0;
    venta.cliente = c;
    if (ahora > 0) { venta.desc = String(ahora).replace('.', ','); venta.descPct = true; }
    else if (antes > 0 && venta.descPct && numero(venta.desc) === antes) venta.desc = '';
  }
  const descDelCliente = () => +venta.cliente?.descuento > 0 && venta.descPct && numero(venta.desc) === +venta.cliente.descuento;

  function elegirCliente(despues) {
    correr(async () => {
      // con internet, de la base (y queda guardada en la PC); sin internet, la lista guardada (sinconexion.js)
      let lista, guardada = null;
      try {
        if (sc.estaSinConexion()) throw Object.assign(new Error('Sin conexión'), { codigo: 'red' });
        lista = (await llamar('clientes')).filter(c => c.activo);
        sc.recordarClientes(lista);
      } catch (e) {
        if (e.codigo !== 'red') throw e;
        sc.marcarSinConexion();
        guardada = sc.clientesGuardados();
        if (!guardada) return aviso('Sin internet, y esta PC todavía no guardó la lista de clientes: se guarda sola cada vez que la app se abre con internet.');
        lista = guardada.lista;
      }
      const cuando = guardada && new Date(guardada.cuando);
      const m = modal('Elegir cliente', `<input class="input" id="buscar-cli" placeholder="Buscar por nombre o teléfono" autocomplete="off" autofocus>
        ${guardada ? `<p class="aviso">📴 Sin internet: la deuda de cada cliente es la de ${cuando.toDateString() === new Date().toDateString() ? 'hoy' : cuando.toLocaleDateString('es-AR')} a las
          ${cuando.toLocaleTimeString('es-AR', { hour: '2-digit', minute: '2-digit', hourCycle: 'h23' })} (la última vez que hubo internet).</p>` : ''}
        <div class="resultados" id="lista-cli"></div>
        <div class="fila fin">${guardada ? '' : '<button class="btn izq" id="nuevo-cli">＋ Nuevo cliente</button>'}<button class="btn" data-cerrar>Cancelar</button></div>`,
        { alCerrar: () => { if (!tactil.matches) $('#escaner')?.focus(); } });   // en el celular no (ver enfocar)
      const elegir = c => { ponerCliente(c); despues?.(); m.cerrar(); pintar(); };
      const pintarLista = () => {
        const f = $('#buscar-cli', m.el).value.trim().toLowerCase();
        const ver = lista.filter(c => !f || c.nombre.toLowerCase().includes(f) || (c.telefono || '').includes(f)).slice(0, 50);
        $('#lista-cli', m.el).innerHTML = ver.map(c => `<button class="resultado" data-id="${c.id}"><span>${esc(c.nombre)}${+c.descuento ? ` <small class="ok">−${cant(c.descuento)}%</small>` : ''}</span><span class="muted">${esc(c.telefono || '')}</span>
          <b class="${+c.saldo > 0.004 ? 'mal' : ''}">${textoSaldo(c.saldo)}</b></button>`).join('') || '<p class="muted sin">No hay clientes con ese nombre.</p>';
        $$('[data-id]', m.el).forEach(b => b.onclick = () => elegir(lista.find(c => c.id === +b.dataset.id)));
      };
      $('#buscar-cli', m.el).oninput = pintarLista;
      $('#buscar-cli', m.el).onkeydown = e => { if (e.key === 'Enter') { e.preventDefault(); $('[data-id]', m.el)?.click(); } };
      if ($('#nuevo-cli', m.el)) $('#nuevo-cli', m.el).onclick = () => {
        const escrito = $('#buscar-cli', m.el).value.trim();
        formCliente(null, false, c => elegir(c));
        $('#f-cli [name=nombre]').value = escrito;
      };
      pintarLista();
    });
  }

  // ---------- Cobrar ----------
  // Antes de grabar: Imprimir (P) o No imprimir (N) graban la venta; Seguir cargando (Esc) vuelve sin grabar nada.
  // Enter elige el botón principal: Imprimir si en Ajustes el ticket es "siempre", si no No imprimir.
  // Devuelve 'imprimir', 'no' o null (seguir cargando).
  function confirmarCobro(tt, efectivo, pc) {
    return new Promise(listo => {
      let eleccion = null;
      const conTicket = ctx.config.ticket === 'siempre';
      const conControl = control.activo(ctx), arca = conControl && venta.factura.estado === 'arca';
      const bloque = conControl && !arca ? null : fe.enCobro(ctx, { total: tt.total, pagos: tt.pagos, cliente: venta.cliente, fija: arca });   // null: factura apagada
      pedidoFactura = null;
      const m = modal(`Cobrar ${plata(tt.total)}`, `
        <dl class="kv">${tt.sena ? `<dt>Seña (ya pagada)</dt><dd>${plata(tt.sena)}</dd>` : ''}${tt.pagos.filter(p => p.monto > 0 || (tt.pagos.length === 1 && !tt.sena)).map(p => `<dt>${esc(formaVisible(p.forma))}</dt><dd>${plata(p.monto)}</dd>`).join('')}
          ${pc > 0 && efectivo > 0 ? `<dt>Paga con</dt><dd>${plata(pc)}</dd><dt>Vuelto</dt><dd class="ok">${plata(pc - efectivo)}</dd>` : ''}${conControl && !bloque && venta.factura.estado !== 'no' ? `<dt>Factura</dt><dd>${esc(control.ESTADOS[arca ? 'pendiente' : venta.factura.estado])}${venta.factura.estado === 'emitida' && venta.factura.numero.trim() ? ` · ${esc(venta.factura.numero.trim())}` : ''}</dd>` : ''}</dl>${bloque ? bloque.html : ''}
        <div class="fila fin"><button class="btn izq" data-cerrar>Seguir cargando <kbd>Esc</kbd></button>
          <button class="btn ${conTicket ? '' : 'primario'}" id="no-imp">No imprimir <kbd>${conTicket ? 'N' : 'Enter'}</kbd></button>
          <button class="btn ${conTicket ? 'primario' : ''}" id="imp">Imprimir <kbd>${conTicket ? 'Enter' : 'P'}</kbd></button></div>`,
        { alCerrar: () => { document.removeEventListener('keydown', tecla, true); listo(eleccion); } });
      m.el.classList.add('v-confirmar');
      bloque?.activar(m.el);
      const elegir = e => {
        if (bloque && !bloque.listo()) return;   // falta el documento del cliente
        eleccion = e; pedidoFactura = bloque?.pedido() ?? null; m.cerrar();
      };
      // teclas antes que nadie (captura): que un Enter no active otra cosa de la pantalla
      const tecla = e => {
        if (bloque?.tecla(e)) return;   // F cambia Ticket / Factura, o se está escribiendo el documento
        const k = e.key.toLowerCase();
        if (k === 'p' || (k === 'enter' && conTicket)) { e.preventDefault(); e.stopPropagation(); elegir('imprimir'); }
        else if (k === 'n' || k === 'enter') { e.preventDefault(); e.stopPropagation(); elegir('no'); }
        else if (e.key === 'F2') { e.preventDefault(); e.stopPropagation(); }   // F2 de nuevo no hace nada
      };
      document.addEventListener('keydown', tecla, true);
      $('#imp', m.el).onclick = () => elegir('imprimir');
      $('#no-imp', m.el).onclick = () => elegir('no');
    });
  }

  // ---------- Vender más de lo que hay: entregas pendientes ----------
  // Si algún producto se vende por más de lo que hay en stock, se pregunta: ¿se lleva todo ahora (el stock estaba mal)
  // o se lleva lo que hay y el resto queda para entregar después, a nombre del cliente o de un nombre?
  // Devuelve { pend: { índice del renglón: cantidad pendiente }, entrega: { nombre, telefono } | null } o null (volver).
  function preguntarFaltantes() {
    const cortos = [], usado = {};
    venta.items.forEach((i, k) => {
      if (!i.producto_id) return;
      const p = cat.producto(i.producto_id); if (!p || p.a_revisar) return;   // creado en caja: el stock todavía no se contó
      // sin subir: lo que se llevó en ventas guardadas sin internet todavía no está descontado del stock del catálogo
      const disp = Math.max(0, +p.stock - sc.llevadoSinSubir(i.producto_id) - (usado[i.producto_id] || 0)), c = +i.cantidad;
      usado[i.producto_id] = (usado[i.producto_id] || 0) + c;
      if (c > disp + 0.0005) cortos.push({ k, nombre: i.nombre, c, disp, kg: p.por_peso ? ' kg' : '' });
    });
    if (!cortos.length) return Promise.resolve({ pend: {}, entrega: null });
    return new Promise(listo => {
      let res = null;
      const m = modal('No alcanza el stock', `<form class="form ancho" id="f-faltan">
        ${sc.estaSinConexion() ? '<p class="aviso">📴 Sin internet: el stock es el de la última vez que hubo conexión, menos lo vendido sin internet. Si no estás seguro, fijate en el estante.</p>' : ''}
        ${cortos.map(x => `<div class="faltante"><div><b>${esc(x.nombre)}</b>: vendés ${cant(x.c)}${x.kg}, hay ${cant(x.disp)}${x.kg} en stock.</div>
          <label class="check"><input type="radio" name="m${x.k}" value="pend" checked> ${x.disp > 0 ? `Se lleva ${cant(x.disp)}${x.kg} ahora y ` : 'No se lleva nada ahora: '}quedan
            <b>${cant(x.c - x.disp)}${x.kg} para entregar</b> cuando llegue la mercadería</label>
          <label class="check"><input type="radio" name="m${x.k}" value="todo"> Se lleva todo ahora (el stock estaba mal cargado)</label></div>`).join('')}
        <div id="ent-datos">${venta.cliente ? `<p class="muted">Lo pendiente queda a nombre de <b>${esc(venta.cliente.nombre)}</b>.</p>`
          : `<div class="fila"><label class="crece">A nombre de<input class="input" name="nombre" maxlength="80" placeholder="Quién lo retira"></label>
              <label class="crece">Teléfono <span class="muted">(opcional)</span><input class="input" name="telefono" maxlength="40" inputmode="tel"></label></div>`}</div>
        <div class="fila fin"><button type="button" class="btn" data-cerrar>Volver a la venta</button><button class="btn primario">Seguir</button></div></form>`,
        { ancho: true, alCerrar: () => listo(res) });
      const f = $('#f-faltan', m.el);
      const hayPend = () => cortos.some(x => f.elements['m' + x.k].value === 'pend');
      const mostrarDatos = () => { $('#ent-datos', m.el).hidden = !hayPend(); };
      f.querySelectorAll('input[type=radio]').forEach(r => { r.onchange = mostrarDatos; });
      mostrarDatos();
      f.onsubmit = e => {
        e.preventDefault();
        const pend = {};
        for (const x of cortos) if (f.elements['m' + x.k].value === 'pend') pend[x.k] = Math.round((x.c - x.disp) * 1000) / 1000;
        let entrega = null;
        if (Object.keys(pend).length && !venta.cliente) {
          const nombre = String(f.elements.nombre.value).trim();
          if (!nombre) { f.elements.nombre.focus(); return aviso('Poné a nombre de quién queda lo que se entrega después'); }
          entrega = { nombre, telefono: String(f.elements.telefono.value).trim() };
        }
        res = { pend, entrega }; m.cerrar();
      };
    });
  }

  // Aviso de entregas pendientes (arriba de Vender) y la lista para entregar lo que ya llegó
  async function cargarEntregas() {
    let lista = [], encs = [];
    try { [lista, encs] = await Promise.all([llamar('entregas_pendientes'), llamar('encargos')]); } catch { return; }
    const cont = $('#entregas'); if (!cont) return;
    const listas = lista.filter(e => e.lista).length, llegaron = encs.filter(e => e.lista).length;
    // arriba de la venta, uno al lado del otro y finos (así el cobro sigue entrando en la pantalla); verdes si ya llegó la mercadería
    cont.innerHTML = (lista.length ? `<div class="v-entregas ${listas ? 'listas' : ''}"><span>📦 <b>${lista.length}</b> entrega${lista.length === 1 ? '' : 's'} pendiente${lista.length === 1 ? '' : 's'}
        ${listas ? ` · <b>${listas} lista${listas === 1 ? '' : 's'} para entregar</b>` : ''}</span>
        <button class="btn chico" id="ver-entregas">Ver</button></div>` : '')
      + (encs.length ? `<div class="v-entregas ${llegaron ? 'listas' : ''}"><span>📋 <b>${encs.length}</b> encargo${encs.length === 1 ? '' : 's'}
        ${llegaron ? ` · <b>llegó lo de ${llegaron}</b>` : ''}</span>
        <button class="btn chico" id="ver-encargos">Ver</button></div>` : '');
    if (lista.length) $('#ver-entregas').onclick = () => verEntregas(lista);
    if (encs.length) $('#ver-encargos').onclick = () => verEncargos(encs, { alPasar: pasarEncargo, alCambiar: () => cargarEntregas() });
  }
  // Un encargo a la venta en curso: al cobrar, su seña se descuenta y el encargo queda entregado
  // Solo lo que llegó: si hay menos que lo encargado, se pasa lo que hay y el resto sigue pendiente en el encargo
  function pasarEncargo(e) {
    if (venta.items.some(i => i.encargo?.id === e.id)) return aviso('Ese encargo ya está en la venta');
    const stock = +(cat.producto(e.producto_id)?.stock ?? e.stock);
    const enVenta = venta.items.filter(i => i.producto_id === e.producto_id).reduce((s, i) => s + +i.cantidad, 0);
    let disp = Math.max(0, stock - enVenta);
    if (!e.por_peso) disp = Math.floor(disp);
    if (!(disp > 0)) return aviso(`Todavía no llegó: de ${e.nombre} hay ${cant(Math.max(0, stock))} en stock. El encargo sigue pendiente.`);
    const n = Math.min(+e.cantidad, disp);
    venta.items.push({ producto_id: e.producto_id, nombre: e.nombre, cantidad: n, precio: null, por_peso: e.por_peso,
      encargo: { id: e.id, numero: e.numero, sena: +e.sena, a_nombre: e.a_nombre, max: n } });
    pintar(); enfocar();
    if (n < +e.cantidad) aviso(`Llegaron ${cant(n)} de ${cant(e.cantidad)}: se pasan ${cant(n)} y quedan ${cant(+e.cantidad - n)} pendientes en el encargo`, 'info');
  }
  function verEntregas(lista) {
    const m = modal('Entregas pendientes', `<div class="tabla-caja"><table class="tabla"><tbody>
      ${lista.map(e => `<tr><td><b>${cant(e.cantidad)}${e.por_peso ? ' kg' : ''} ${esc(e.nombre)}</b>
          <div class="muted chico">${esc(e.a_nombre)}${e.telefono ? ' · ' + esc(e.telefono) : ''} · venta #${e.venta} del ${new Date(e.fecha).toLocaleDateString('es-AR')}</div></td>
        <td class="num">${e.lista ? `<button class="btn primario chico" data-entregar="${e.id}">Entregar</button>`
          : `<span class="muted chico">Hay ${cant(e.stock)} en stock</span>`}</td></tr>`).join('')}</tbody></table></div>
      <p class="muted chico">Lo pendiente ya está cobrado: al entregarlo sale del stock, sin plata. Llega cuando se carga la compra.</p>
      <div class="fila fin"><button class="btn" data-cerrar>Cerrar</button></div>`, { ancho: true });
    $$('[data-entregar]', m.el).forEach(b => b.onclick = () => correr(async () => {
      const r = await llamar('entregar_pendiente', { p_id: +b.dataset.entregar });
      aviso(`Entregado: ${cant(r.cantidad)} ${r.nombre} a ${r.a_nombre}`, 'ok');
      m.cerrar(); cat.actualizar().catch(() => {}); cargarEntregas();
    }));
  }

  let cobrando = false;
  async function cobrar() {
    if (cobrando) return;
    if (!venta.items.length) return aviso('La venta no tiene productos');
    if (!caja.turno) return abrirCaja(caja, () => ctx.recargar());   // la venta en curso se mantiene: después se cobra
    const deMas = venta.items.find(i => i.encargo && +i.cantidad > i.encargo.max + 0.0005);
    if (deMas) return aviso(`Del encargo #${deMas.encargo.numero} se pueden entregar ${cant(deMas.encargo.max)} (lo que llegó y falta entregar)`);
    // módulo envases: llenos que deja y vacíos que retira (canje, comodato, depósito o venta). El depósito o la venta del envase
    // se suman a la venta como renglones marcados envase (la base controla que coincidan con lo que corresponde).
    let env;
    cobrando = true;
    try { env = await elegirEnvasesVenta(venta.items.filter(i => !i.envase), venta.cliente, venta.envases || []); } finally { cobrando = false; }
    if (!env) return enfocar();
    const otros = venta.items.filter(i => !i.envase);
    if (otros.length !== venta.items.length || env.cargos.length) {
      venta.items = otros.concat(env.cargos.map(x => ({ producto_id: null, nombre: x.nombre, cantidad: 1, importe: x.importe, envase: true })));
      pintar();
    }
    venta.envases = env.envases;
    const tt = totales();
    if (venta.dos) {
      if (!(numero(venta.dos.monto1) > 0)) { $('#m1')?.focus(); return aviso('Poné cuánto paga con el primer medio'); }
      if (venta.dos.forma1 === venta.dos.forma2) return aviso('Elegiste dos veces el mismo medio de pago');
    }
    if (tt.pagos.some(p => p.forma === 'Fiado') && !venta.cliente) return aviso('Para vender a cuenta corriente elegí el cliente');
    const efectivo = tt.pagos.filter(p => p.forma === 'Efectivo').reduce((s, p) => s + p.monto, 0), pc = numero(venta.pagaCon);
    if (pc > 0 && pc < efectivo) { $('#paga-con')?.focus(); return aviso(`Con ${plata(pc)} no alcanza: faltan ${plata(efectivo - pc)}`); }
    const args = {
      p_clave: venta.clave,
      p_items: venta.items.map(i => i.producto_id ? { producto_id: i.producto_id, cantidad: i.cantidad, ...(i.precio != null ? { precio: i.precio } : {}),
        ...(i.etiqueta != null ? { importe: i.etiqueta } : {}) } : { nombre: i.nombre, importe: i.importe, ...(i.nuevo ? { nuevo: i.nuevo } : {}), ...(i.envase ? { envase: true } : {}) }),
      p_pagos: [...(tt.sena ? [{ forma: 'Seña', base: tt.sena }] : []), ...tt.pagos.filter(p => p.base > 0).map(p => ({ forma: p.forma, base: p.base }))],
      p_encargos: venta.items.filter(i => i.encargo).map(i => ({ id: i.encargo.id, cantidad: i.cantidad })),
      p_paga_con: pc > 0 ? pc : null, p_cliente_id: venta.cliente?.id ?? null, p_forzar_limite: false,
      p_descuento: tt.descuento, p_autorizacion: null, p_sin_promos: venta.sinPromos, p_promos: tt.promo,
      ...(venta.envases?.length ? { p_envases: venta.envases } : {}),
    };
    cobrando = true;
    try {
      const faltan = await preguntarFaltantes();
      if (!faltan) return enfocar();   // volvió a la venta: no se grabó nada
      args.p_items = args.p_items.map((it, k) => faltan.pend[k] ? { ...it, pendiente: faltan.pend[k] } : it);
      if (faltan.entrega) args.p_entrega = faltan.entrega;
      const eleccion = await confirmarCobro(tt, efectivo, pc);
      if (!eleccion) return enfocar();   // Esc: sigue cargando, no se grabó nada
      const factura = pedidoFactura, clave = args.p_clave;
      control.anotar(ctx, clave, venta.factura);
      fe.anotar(ctx, clave, factura);   // en esta PC: se pide cuando la venta esté en la base
      await correr(async () => {
        let r;
        for (;;) {
          if (sc.estaSinConexion()) return guardarSinConexion(args, tt, pc, efectivo, eleccion);
          try { await sc.resolverNuevos(args); r = await llamar('registrar_venta', args); break; } catch (err) {
            if (err.codigo === 'red') { sc.marcarSinConexion(); return guardarSinConexion(args, tt, pc, efectivo, eleccion); }
            if (err.codigo === 'limite') {   // pasaría el límite de cuenta corriente: no se registró nada
              if (!await confirmar('Límite de cuenta corriente', err.message + '. ¿Cargarla igual a la cuenta?', 'Cargar igual')) return;
              args.p_forzar_limite = true;
            } else if (err.codigo === 'promos') {   // cambió una promoción (o el día): se vuelven a pedir y se revisa la venta
              promos = await llamar('promociones_vigentes').catch(() => promos);
              pintar(); aviso(err.message, 'info'); return;
            } else if (err.codigo === 'autorizacion') {   // descuento por encima del tope del empleado
              const token = await pedirAutorizacion(ctx.usuarios, err.message);
              if (!token) return;
              args.p_autorizacion = token;
            } else throw err;
          }
        }
        venta = vacia(); pintar(); enfocar();
        if (r.repetida) aviso(`Esta venta ya se había registrado como #${r.numero} (${plata(r.total)}): no se cobró de nuevo`, 'info');
        else {
          ventaLista(r, pc > 0 && efectivo ? pc - efectivo : 0);
          if (r.pendientes?.length) aviso(`Para entregar después: ${r.pendientes.map(e => `${cant(e.cantidad)} ${e.nombre}`).join(', ')} (${r.pendientes[0].a_nombre})`, 'info');
        }
        cargarEntregas();
        control.enviar(ctx, clave).catch(() => {});   // no se espera; si falla, se reintenta solo
        if (factura) fe.facturar(ctx, clave, r, eleccion === 'imprimir').catch(() => {});   // no se espera: la venta ya está
        else if (eleccion === 'imprimir') imprimir(ticketVenta(r, ctx.config));
        cat.actualizar().then(pintar).catch(() => {});
      });
    } finally { cobrando = false; }
  }

  // Sin internet: la venta queda guardada en esta PC tal como se cobró (precios y promociones de este momento) y se sube
  // después (sinconexion.js), también con lo que queda para entregar después. Los encargos necesitan internet: la venta sigue en pantalla.
  // A cuenta corriente sí: el límite se mira con la deuda guardada en la PC más lo fiado sin internet; si lo pasa, se avisa y se
  // puede seguir (al subirla la base no la frena: la mercadería ya se llevó).
  async function guardarSinConexion(args, tt, pc, efectivo, eleccion) {
    if (tt.sena || args.p_encargos.length) return aviso('Sin internet no se puede entregar encargos. Esperá que vuelva internet.');
    const fiado = r2(tt.pagos.filter(p => p.forma === 'Fiado' && p.base > 0).reduce((s, p) => s + p.monto, 0));
    const c = venta.cliente;
    if (fiado > 0 && +c?.limite > 0) {
      const deuda = r2((+c.saldo || 0) + sc.fiadoSinSubir(c.id) + fiado);
      if (deuda > +c.limite + 0.004 && !await confirmar('Límite de cuenta corriente',
        `${c.nombre} quedaría debiendo ${plata(deuda)} y su límite es ${plata(c.limite)}. Sin internet, la deuda es la de la última vez que hubo conexión. ¿Cargarla igual a la cuenta?`,
        'Cargar igual')) return;
    }
    const ahora = new Date().toISOString();
    const items = args.p_items.map((it, k) => {
      const i = venta.items[k];
      // (un producto nuevo ya creado al intentar cobrar viene con su precio y lista)
      return it.producto_id && i.producto_id ? { ...it, precio: precioDe(i), lista: cat.producto(i.producto_id)?.precio ?? precioDe(i) } : it;
    });
    const promosSc = tt.aplicadas.filter(a => a.descuento > 0).map(a => ({ k: a.k, promocion_id: a.promocion_id, descuento: a.descuento }));
    sc.guardarVenta({
      clave: args.p_clave, fecha: ahora, usuario: ctx.yo.nombre, total: tt.total, cliente_id: c?.id ?? null, fiado,
      resumen: ((fiado > 0 ? `A cuenta de ${c.nombre}: ` : '') + venta.items.map((i, k) => `${cant(i.cantidad)} ${i.nombre}${args.p_items[k].pendiente
        ? ` (${cant(args.p_items[k].pendiente)} para entregar)` : ''}`).join(', ')).slice(0, 200),
      args: { ...args, p_items: items, p_promos: null, p_autorizacion: null, p_encargos: null,
        p_sin_conexion: { fecha: ahora, usuario_id: ctx.yo.id, promos: promosSc } },
    });
    // el ticket, armado acá (sin número: lo pone la base al subirla)
    const ticket = { numero: 'S/C', fecha: ahora, cliente: venta.cliente, subtotal: tt.subtotal, descuento: tt.descuento, total: tt.total,
      descuento_promos: tt.promo, paga_con: pc > 0 ? pc : null,
      items: venta.items.map((i, k) => { const pr = promoDe(tt.aplicadas, k); return { nombre: i.nombre, cantidad: i.producto_id ? i.cantidad : 1, por_peso: i.por_peso,
        precio: i.producto_id ? precioDe(i) : i.importe, importe: r2(importe(i) - (pr?.descuento || 0)), promo: pr?.descuento || 0, promo_nombre: pr?.nombre }; }),
      pagos: tt.pagos.filter(p => p.base > 0).map(p => ({ forma: p.forma, monto: p.monto, recargo: p.recargo, pct_recargo: pct(p.forma) })),
      pendientes: venta.items.flatMap((i, k) => args.p_items[k].pendiente ? [{ nombre: i.nombre, cantidad: args.p_items[k].pendiente,
        a_nombre: args.p_entrega?.nombre || c?.nombre }] : []) };
    venta = vacia(); pintar(); enfocar();
    ventaLista({ total: tt.total }, pc > 0 && efectivo ? pc - efectivo : 0, true);
    if (eleccion === 'imprimir') imprimir(ticketVenta(ticket, ctx.config));
  }

  $('#sonido').onclick = e => {
    const si = !conSonido();
    try { localStorage.setItem('vender-sonido', si ? 'si' : 'no'); } catch { /* sin almacenamiento */ }
    e.currentTarget.textContent = si ? '🔊' : '🔇'; e.currentTarget.setAttribute('aria-pressed', String(si));
    if (si) bip();
    enfocar();
  };
  if ($('#abrir-caja')) $('#abrir-caja').onclick = () => abrirCaja(caja, () => ctx.recargar());
  $('#encargo').onclick = () => nuevoEncargo({ formas: caja.formas_pago, alGuardar: () => cargarEntregas() });
  $('#vaciar').onclick = async () => { if (!venta.items.length || await confirmar('Vaciar', '¿Sacar todos los productos de la venta?', 'Vaciar')) { venta = vacia(); pintar(); enfocar(); } };
  escaner.onblur = () => setTimeout(() => { if (document.activeElement !== escaner) res.hidden = true; }, 150);
  ctx.alTeclear(e => {
    if (accesoRapido(e)) return;
    if (e.key === 'F2') { e.preventDefault(); cobrar(); }
    if (e.key === 'F1') { e.preventDefault(); venta.forma = 'Efectivo'; venta.dos = null; pintar(); }
    // F3: Cuenta corriente (en esta sección no abre el "buscar en la página" del navegador). Sin cliente, primero lo pide.
    if (e.key === 'F3') {
      e.preventDefault();
      if (document.querySelector('.modal-fondo')) return;
      if (!venta.cliente) return elegirCliente(() => { venta.forma = 'Fiado'; venta.dos = null; });
      venta.forma = 'Fiado'; venta.dos = null; pintar(); enfocar();
    }
  });
  pintar();
  cargarEntregas();
  // Al entrar, listo para escanear: el cursor en el buscador. (autofocus solo anda la primera vez que se abre la página; al
  // volver a Vender desde otra sección no.) Si se llegó pasando por el menú con las flechas, app.js deja el foco en el menú;
  // con una ventana abierta (el recorrido de bienvenida, por ejemplo) el foco queda en ella.
  if (!document.querySelector('.modal-fondo')) enfocar();
}
