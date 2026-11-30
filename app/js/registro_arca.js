// Comprobantes → Registro de ARCA (solo el dueño): cada llamada a ARCA, con su resultado y el motivo si no salió. No cambia nada.
import { llamar } from './base.js';
import { $, $$, esc, hoyDia, sumarDias, correr, modal } from './ui.js';
import { etiqueta } from './factura.js';

const VER = [['', 'Todo'], ['rechazos', 'Rechazos y errores'], ['sin_respuesta', 'Sin respuesta']];
const COMO = { ok: ['bien', 'Bien'], rechazo: ['alerta', 'Rechazado'], error: ['alerta', 'Error'], sin_respuesta: ['pendiente', 'Sin respuesta'] };
const QUE = { loginCms: 'Ingreso a ARCA', FECAESolicitar: 'Pedir el CAE', FECompConsultar: 'Consultar un comprobante', FECompUltimoAutorizado: 'Último número usado', FEDummy: 'Estado del servicio',
  FEParamGetPtosVenta: 'Puntos de venta', FEParamGetCondicionIvaReceptor: 'Condiciones frente al IVA', FEParamGetTiposIva: 'Alícuotas de IVA', FEParamGetTiposTributos: 'Otros tributos' };
const cuando = iso => new Date(iso).toLocaleString('es-AR', { day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit', second: '2-digit', hourCycle: 'h23' });
const como = r => `<span class="etiqueta ${COMO[r.resultado][0]}">${COMO[r.resultado][1]}</span>`;
const que = r => QUE[r.operacion] || r.operacion;
const tarda = ms => `${(ms / 1000).toLocaleString('es-AR', { maximumFractionDigits: 1 })} s`;
// Un renglón por etiqueta, con sangría, para leerlo
function acomodar(xml) {
  let n = 0;
  return xml.replace(/>\s*</g, '>\n<').split('\n').map(r => {
    if (/^<\//.test(r)) n = Math.max(n - 1, 0);
    const s = '  '.repeat(n) + r;
    if (/^<[^/?!][^>]*[^/]>$|^<\w>$/.test(r) && !/<\//.test(r)) n++;
    return s;
  }).join('\n');
}
const tabla = (l, conComprobante) => `<thead><tr><th>Cuándo</th><th>Qué</th>${conComprobante ? '<th>Comprobante</th>' : ''}<th>Resultado</th><th>Quién</th><th class="num">Tardó</th></tr></thead><tbody>
  ${l.map(r => `<tr class="clic" data-ll="${r.id}" tabindex="0"><td>${cuando(r.fecha)}</td><td>${esc(que(r))}</td>${conComprobante ? `<td>${r.comprobante ? etiqueta(r.comprobante) : ''}</td>` : ''}
    <td>${como(r)}${r.mensaje ? `<div class="muted chico">${esc(r.mensaje)}</div>` : ''}</td><td>${esc(r.usuario || '')}</td><td class="num">${tarda(r.ms)}</td></tr>`).join('')}</tbody>`;
function alTocar(raiz, antes = () => {}) {
  $$('[data-ll]', raiz).forEach(tr => {
    tr.onclick = () => { antes(); correr(() => verLlamada(+tr.dataset.ll)); };
    tr.onkeydown = e => { if (e.key === 'Enter') tr.onclick(); };
  });
}

async function verLlamada(id) {
  const r = await llamar('fe_ver_llamada', { p_id: id });
  const xml = (t, x) => x ? `<details><summary>${t}</summary><textarea class="input" rows="10" readonly aria-label="${t}">${esc(acomodar(x))}</textarea></details>` : '';
  modal(que(r), `<p>${como(r)}</p>${r.mensaje ? `<p class="${r.resultado === 'ok' ? 'muted' : 'mal'}">${esc(r.mensaje)}</p>` : ''}
    <dl class="kv"><dt>Cuándo</dt><dd>${cuando(r.fecha)}</dd><dt>Tardó</dt><dd>${tarda(r.ms)}</dd>${r.usuario ? `<dt>Quién</dt><dd>${esc(r.usuario)}</dd>` : ''}
      ${r.comprobante ? `<dt>Comprobante</dt><dd>${etiqueta(r.comprobante)}</dd>` : ''}${r.codigo ? `<dt>Código</dt><dd>${esc(r.codigo)}</dd>` : ''}</dl>
    ${xml('Lo que se le mandó', r.enviado)}${xml('Lo que respondió', r.recibido)}
    <div class="fila fin"><button class="btn primario" data-cerrar>Cerrar</button></div>`, { ancho: true });
}

// El historial de un comprobante
export async function historial(c) {
  const r = await llamar('fe_ver_registro', { p: { comprobante_id: c.id } });
  const m = modal('Historial con ARCA', `<p>${etiqueta(c)}</p>${r.llamadas.length ? `<div class="tabla-caja c-tabla"><table class="tabla">${tabla(r.llamadas, false)}</table></div>`
    : '<p class="muted">No hay nada anotado (el registro empezó después, o ya pasó un año).</p>'}
    <div class="fila fin"><button class="btn primario" data-cerrar>Cerrar</button></div>`, { ancho: true });
  alTocar(m.el);
}

const f = { ver: '', desde: '', hasta: '' };
// Dentro de Comprobantes
export async function registroArca(el) {
  if (!f.desde) Object.assign(f, { desde: sumarDias(hoyDia(), -7), hasta: hoyDia() });
  el.innerHTML = `<div class="c-filtros"><div class="chips">${VER.map(([k, t]) => `<button type="button" class="chip" data-ver="${k}">${t}</button>`).join('')}</div>
      <label>Desde <input class="input" type="date" id="ra-desde" value="${f.desde}"></label><label>Hasta <input class="input" type="date" id="ra-hasta" value="${f.hasta}"></label></div>
    <p class="muted chico" id="ra-nota"></p><div class="tabla-caja c-tabla"><table class="tabla" id="ra-tabla"></table></div>
    <p class="muted chico">Cada vez que la app le habla a ARCA queda anotado acá, durante un año. No se guardan el certificado, la clave ni el acceso.</p>`;
  let pedido = 0;
  async function cargar() {
    const n = ++pedido, r = await llamar('fe_ver_registro', { p: { ...f } });
    const t = $('#ra-tabla', el);
    if (n !== pedido || !t) return;
    $$('[data-ver]', el).forEach(b => b.classList.toggle('elegido', b.dataset.ver === f.ver));
    $('#ra-nota', el).textContent = r.cantidad > r.llamadas.length ? `Se muestran las últimas ${r.llamadas.length} de ${r.cantidad}: achicá las fechas.` : '';
    t.innerHTML = r.llamadas.length ? tabla(r.llamadas, true) : `<tbody><tr><td class="muted vacio">${f.ver === 'rechazos' ? 'Ningún rechazo ni error en esas fechas.' : 'No hay nada anotado en esas fechas.'}</td></tr></tbody>`;
    alTocar(t);
  }
  $$('[data-ver]', el).forEach(b => b.onclick = () => { f.ver = b.dataset.ver; correr(cargar); });
  for (const k of ['desde', 'hasta']) $(`#ra-${k}`, el).onchange = e => { f[k] = e.target.value; correr(cargar); };
  await cargar();
}
