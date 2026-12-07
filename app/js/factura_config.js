// Factura electrónica (ARCA): datos fiscales, certificado y prueba de conexión. Solo el dueño de un negocio con el módulo
// factura_electronica. Se abre desde Ajustes. El certificado se pide y se carga con la función "arca" de Supabase: la clave
// privada se genera allá y nunca pasa por el navegador.
import { llamar, funcion } from './base.js';
import { $, $$, esc, aviso, correr, confirmar, subpantalla, formaVisible } from './ui.js';

const CONDICIONES = { monotributo: 'Monotributo', responsable_inscripto: 'Responsable inscripto', exento: 'Exento' };
const MODOS = { ticket: 'Ticket', factura: 'Factura', forma: 'Según la forma de pago' };
const INTERNOS = { informar: 'Solo informarlos (el precio completo lleva IVA)', no_gravado: 'Como no gravado (no llevan IVA)', tributo: 'Como tributo (no llevan IVA)' };
const fecha = iso => iso ? new Date(iso).toLocaleDateString('es-AR') : '';
const cuitConGuiones = c => c ? `${c.slice(0, 2)}-${c.slice(2, 10)}-${c.slice(10)}` : '';

export async function pantallaFacturaConfig(vista, ctx, alVolver) {
  let [c, caja] = await Promise.all([llamar('fe_configuracion'), llamar('estado_caja')]);
  const sub = subpantalla(alVolver);

  function pintar() {
    const dias = c.certificado ? Math.floor((Date.parse(c.certificado.vence) - Date.now()) / 86400000) : null;
    vista.innerHTML = `<div class="fila"><button type="button" class="btn" id="fe-volver">← Ajustes</button></div>
      <h2>Factura electrónica</h2>
      <p class="muted">Por ahora solo en <b>homologación</b> (las pruebas de ARCA): lo que se emita no tiene valor fiscal.</p>
      <form class="form ancho recuadro-blanco" id="fe-datos">
        <h3>Datos fiscales</h3>
        <div class="fila"><label class="crece">CUIT<input class="input" name="cuit" maxlength="13" inputmode="numeric" value="${esc(cuitConGuiones(c.cuit))}"></label>
          <label class="crece">Razón social<input class="input" name="razon_social" maxlength="120" value="${esc(c.razon_social)}"></label></div>
        <div class="fila"><label class="crece">Condición frente al IVA<select class="input" name="condicion_iva"><option value="">Elegir…</option>
          ${Object.entries(CONDICIONES).map(([v, t]) => `<option value="${v}" ${c.condicion_iva === v ? 'selected' : ''}>${t}</option>`).join('')}</select></label>
          <label class="crece">Punto de venta<input class="input" name="punto_venta" maxlength="5" inputmode="numeric" value="${c.punto_venta ?? ''}"></label></div>
        <label>Domicilio comercial<input class="input" name="domicilio" maxlength="120" value="${esc(c.domicilio)}"></label>
        <div class="fila"><label class="crece">Ingresos brutos<input class="input" name="iibb" maxlength="40" value="${esc(c.iibb)}"></label>
          <label class="crece">Inicio de actividades<input class="input" type="date" name="inicio_actividades" value="${esc(c.inicio_actividades || '')}"></label></div>
        <label id="fe-internos" ${c.condicion_iva === 'responsable_inscripto' ? '' : 'hidden'}>Impuestos internos incluidos en los precios <span class="muted">(preguntale a tu contador: cambia el IVA de la factura)</span>
          <select class="input" name="internos_modo"><option value="">Elegir…</option>${Object.entries(INTERNOS).map(([v, t]) => `<option value="${v}" ${c.internos_modo === v ? 'selected' : ''}>${t}</option>`).join('')}</select></label>
        <label>Al cobrar, viene marcado<select class="input" name="modo">${Object.entries(MODOS).map(([v, t]) => `<option value="${v}" ${c.modo === v ? 'selected' : ''}>${t}</option>`).join('')}</select></label>
        <fieldset id="fe-formas" ${c.modo === 'forma' ? '' : 'hidden'}><legend>Factura con estas formas de pago</legend>
          ${[...caja.formas_pago, 'Fiado'].map(f => `<label class="check"><input type="checkbox" name="forma" value="${esc(f)}" ${c.formas_factura.includes(f) ? 'checked' : ''}> ${esc(formaVisible(f))}</label>`).join('')}</fieldset>
        <label class="check"><input type="checkbox" name="activa" ${c.activa ? 'checked' : ''}> Factura electrónica activada</label>
        <div class="fila"><button class="btn primario">Guardar</button></div>
      </form>
      <div class="form ancho recuadro-blanco"><h3>Certificado de ARCA</h3>
        ${c.certificado ? `<p>✅ <b>${esc(c.certificado.alias)}</b> · CUIT ${esc(cuitConGuiones(c.certificado.cuit))} · vence el ${fecha(c.certificado.vence)}</p>
          ${dias < 30 ? `<p class="mal">${dias < 0 ? 'Está vencido' : `Vence en ${dias} día${dias === 1 ? '' : 's'}`}: generá un pedido nuevo.</p>` : ''}` : '<p class="muted">Todavía no hay un certificado cargado.</p>'}
        <p class="muted chico">1. Generá el pedido y descargalo. 2. Subilo a ARCA y copiá el certificado que devuelve. 3. Pegalo acá.
          La clave privada queda guardada, cifrada, en el servidor: no hay que descargarla ni copiarla.</p>
        <form id="fe-pedido" class="fila"><label class="crece">Nombre del certificado<input class="input" name="alias" maxlength="40" required value="${esc(c.pedido?.alias || 'vendalia')}"></label>
          <label class="crece">CUIT de quien lo pide<input class="input" name="cuit" maxlength="13" inputmode="numeric" required value="${esc(cuitConGuiones(c.pedido?.cuit || c.cuit))}"></label>
          <button class="btn">Generar pedido</button></form>
        ${c.pedido ? `<p>Pedido del ${fecha(c.pedido.creado)} · <button type="button" class="link" id="fe-csr">Descargar (.csr)</button></p>
          <form id="fe-cert"><label>Certificado que devolvió ARCA<textarea class="input" name="certificado" rows="6" required placeholder="-----BEGIN CERTIFICATE-----"></textarea></label>
          <div class="fila"><button class="btn primario">Cargar certificado</button></div></form>` : ''}
      </div>
      <div class="form ancho recuadro-blanco"><h3>Conexión</h3>
        <div class="fila"><button type="button" class="btn" id="fe-probar">Probar la conexión con ARCA</button></div>
        <ul id="fe-pasos"></ul></div>`;

    $('#fe-volver').onclick = () => sub.cerrar();
    const f = $('#fe-datos');
    f.modo.onchange = () => { $('#fe-formas').hidden = f.modo.value !== 'forma'; };
    f.condicion_iva.onchange = () => { $('#fe-internos').hidden = f.condicion_iva.value !== 'responsable_inscripto'; };
    f.onsubmit = e => {
      e.preventDefault();
      const d = Object.fromEntries(['cuit', 'razon_social', 'condicion_iva', 'punto_venta', 'domicilio', 'iibb', 'inicio_actividades', 'modo', 'internos_modo'].map(k => [k, f[k].value.trim()]));
      correr(async () => {
        c = await llamar('fe_guardar_config', { p: { ...d, activa: f.activa.checked, formas_factura: $$('[name=forma]', f).filter(x => x.checked).map(x => x.value) } });
        pintar(); aviso('Datos guardados', 'ok');
      });
    };
    $('#fe-pedido').onsubmit = async e => {
      e.preventDefault();
      const d = new FormData(e.target);
      if (c.pedido && !await confirmar('Generar otro pedido', 'El pedido anterior deja de servir: si ya lo subiste a ARCA, ese certificado no se va a poder cargar.', 'Generar otro')) return;
      correr(async () => {
        await funcion('arca', { accion: 'generar_pedido', alias: String(d.get('alias')).trim(), cuit: d.get('cuit') });
        c = await llamar('fe_configuracion'); pintar(); aviso('Pedido generado: descargalo y subilo a ARCA', 'ok');
      });
    };
    if (c.pedido) {
      $('#fe-csr').onclick = () => {
        const url = URL.createObjectURL(new Blob([c.pedido.csr], { type: 'application/pkcs10' }));
        Object.assign(document.createElement('a'), { href: url, download: `${c.pedido.alias}.csr` }).click();
        setTimeout(() => URL.revokeObjectURL(url), 5000);
      };
      $('#fe-cert').onsubmit = e => {
        e.preventDefault();
        const certificado = new FormData(e.target).get('certificado');
        correr(async () => {
          await funcion('arca', { accion: 'cargar_certificado', certificado });
          c = await llamar('fe_configuracion'); pintar(); aviso('Certificado cargado', 'ok');
        });
      };
    }
    $('#fe-probar').onclick = e => {
      const b = e.currentTarget;
      b.disabled = true; $('#fe-pasos').innerHTML = '<li class="muted">Probando…</li>';
      correr(async () => {
        try {
          const r = await funcion('arca', { accion: 'probar' });
          $('#fe-pasos').innerHTML = r.pasos.map(p => `<li>${p.ok ? '✅' : '❌'} <b>${esc(p.paso)}</b>: ${esc(p.detalle)}</li>`).join('');
        } catch (err) { $('#fe-pasos').innerHTML = ''; throw err; } finally { b.disabled = false; }
      });
    };
  }
  pintar();
}
