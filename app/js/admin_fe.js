// Panel de CarMa-Soft → Factura electrónica: las alícuotas de IVA, sus reemplazos con fecha y el tope para no identificar al consumidor final.
// Valen para todos los negocios. rpc y hacer son los del panel (admin.js).
import { $, $$, esc, plata, dia, numero, sumarDias, aviso, modal, confirmar } from './ui.js';

export async function facturaElectronica(rpc, hacer) {
  let r = await rpc('plataforma_fe');
  const m = modal('Factura electrónica', '<div id="pf"></div>', { ancho: true });
  const nombre = c => r.alicuotas.find(a => a.codigo === c)?.nombre || c;
  // Los que todavía no empezaron (el resto queda como historia)
  const cambioDe = c => [...r.cambios].reverse().find(k => k.de === c && k.desde > r.hoy);
  const guardar = (fn, ok) => hacer(async () => { r = await fn(); pintar(); aviso(ok, 'ok'); });

  function pintar() {
    $('#pf', m.el).innerHTML = `<p class="muted chico">Vale para todos los negocios y no hace falta actualizar la app. Los precios de venta no cambian: cambia cómo se separa el neto y el IVA.</p>
      <h3>Alícuotas de IVA</h3>
      <div class="tabla-caja c-tabla"><table class="tabla"><thead><tr><th>IVA</th><th>Código de ARCA</th><th class="num">Productos</th><th></th></tr></thead><tbody>
        ${r.alicuotas.map(a => { const k = cambioDe(a.codigo); return `<tr><td><b>${esc(a.nombre)}</b>
            ${a.vigente !== a.codigo ? ` <span class="etiqueta info">se usa ${esc(nombre(a.vigente))}</span>` : a.ofrecer ? '' : ' <span class="etiqueta pendiente">no se ofrece</span>'}
            ${k ? `<div class="aviso-chico">Desde el ${dia(k.desde)} pasa a ${esc(nombre(k.a))} · <button type="button" class="link" data-quitar="${k.id}">sacar</button></div>` : ''}</td>
          <td>${a.arca_id ?? ''}</td><td class="num">${a.productos}</td>
          <td class="num">${a.tipo === 'gravado' ? `<button type="button" class="btn chico" data-reemplazar="${esc(a.codigo)}">Reemplazar</button> ` : ''}<button type="button" class="btn chico" data-ofrecer="${esc(a.codigo)}">${a.ofrecer ? 'Dejar de ofrecer' : 'Ofrecer'}</button></td></tr>`; }).join('')}</tbody></table></div>
      <form class="form" id="pf-nueva"><div class="fila"><label class="crece">Alícuota nueva (%)<input class="input" name="pct" inputmode="decimal" autocomplete="off" required placeholder="15"></label>
        <label class="crece">Código de ARCA<input class="input" name="arca_id" inputmode="numeric" autocomplete="off" required></label><button class="btn">Agregar</button></div>
        <p class="muted chico">El código lo muestra "Probar la conexión" (Ajustes → Factura electrónica de un negocio), en "Alícuotas de IVA".</p></form>
      ${r.cambios.some(k => k.desde <= r.hoy) ? `<details><summary>Reemplazos que ya empezaron</summary>${r.cambios.filter(k => k.desde <= r.hoy).map(k => `<p class="muted chico">${dia(k.desde)}: ${esc(nombre(k.de))} → ${esc(nombre(k.a))}</p>`).join('')}</details>` : ''}
      <h3>Consumidor final sin identificar</h3>
      <form class="form" id="pf-tope"><div class="fila"><label class="crece">Desde este importe hay que poner DNI o CUIT<input class="input" name="tope" inputmode="decimal" autocomplete="off" required value="${esc((+r.tope).toLocaleString('es-AR'))}"></label>
        <button class="btn">Guardar</button></div></form>
      <div class="fila fin"><button type="button" class="btn primario" data-cerrar>Cerrar</button></div>`;
    $$('[data-cerrar]', m.el).forEach(b => b.onclick = () => m.cerrar());
    $('#pf-nueva', m.el).onsubmit = async e => {
      e.preventDefault();
      const f = e.target, pct = numero(f.pct.value), arca_id = f.arca_id.value.trim();
      if (!(pct >= 0)) return aviso('Poné el porcentaje');
      if (!await confirmar('Agregar alícuota', `¿Agregar ${String(pct).replace('.', ',')}% con el código ${arca_id} de ARCA? La van a poder elegir todos los negocios.`, 'Agregar')) return;
      guardar(() => rpc('plataforma_fe_alicuota', { p: { pct, arca_id } }), 'Alícuota agregada');
    };
    $('#pf-tope', m.el).onsubmit = async e => {
      e.preventDefault();
      const tope = numero(e.target.tope.value.replaceAll('.', ''));   // los puntos son de miles
      if (!(tope > 0)) return aviso('Poné el importe');
      if (!await confirmar('Cambiar el tope', `¿Pasar de ${plata(r.tope)} a ${plata(tope)}? Vale para todos los negocios desde ahora.`, 'Cambiar')) return;
      guardar(() => rpc('plataforma_fe_tope', { p_tope: tope }), 'Tope guardado');
    };
    $$('[data-ofrecer]', m.el).forEach(b => b.onclick = async () => {
      const a = r.alicuotas.find(x => x.codigo === b.dataset.ofrecer);
      if (a.ofrecer && !await confirmar('Dejar de ofrecer', `¿Que no se pueda elegir más ${a.nombre}? Los productos que la tienen la siguen usando.`, 'Dejar de ofrecer')) return;
      guardar(() => rpc('plataforma_fe_ofrecer', { p_codigo: a.codigo, p_ofrecer: !a.ofrecer }), a.ofrecer ? 'Ya no se ofrece' : 'Se ofrece de nuevo');
    });
    $$('[data-quitar]', m.el).forEach(b => b.onclick = async () => {
      if (await confirmar('Sacar el reemplazo', '¿Sacar ese reemplazo programado?', 'Sacar')) guardar(() => rpc('plataforma_fe_quitar_cambio', { p_id: +b.dataset.quitar }), 'Reemplazo sacado');
    });
    $$('[data-reemplazar]', m.el).forEach(b => b.onclick = () => reemplazar(r.alicuotas.find(a => a.codigo === b.dataset.reemplazar)));
  }

  function reemplazar(a) {
    const otras = r.alicuotas.filter(x => x.ofrecer && x.codigo !== a.codigo);
    const n = modal(`Reemplazar ${a.nombre}`, `<form class="form" id="pf-cambio">
      <p class="muted chico">Desde ese día, en todos los negocios, las ventas de los productos con ${esc(a.nombre)} se facturan con la otra. No hay que tocar los productos. Las facturas de antes y sus notas de crédito no cambian.</p>
      <label>Pasa a<select class="input" name="a">${otras.map(x => `<option value="${esc(x.codigo)}">${esc(x.nombre)}</option>`).join('')}</select></label>
      <label>Desde el día<input class="input" type="date" name="desde" min="${r.hoy}" value="${sumarDias(r.hoy, 1)}" required></label>
      <div class="fila fin"><button type="button" class="btn" data-cerrar>Cancelar</button><button class="btn primario">Programar</button></div></form>`);
    $('#pf-cambio', n.el).onsubmit = async e => {
      e.preventDefault();
      const p_a = e.target.a.value, p_desde = e.target.desde.value;
      if (p_desde <= r.hoy && !await confirmar('Empieza hoy', `¿Que ${a.nombre} pase a ${nombre(p_a)} desde hoy? Se aplica ya mismo y no se puede sacar (se corrige programando otro al revés).`, 'Aplicar')) return;
      guardar(async () => { const x = await rpc('plataforma_fe_cambio', { p_de: a.codigo, p_a, p_desde }); n.cerrar(); return x; }, 'Reemplazo programado');
    };
  }
  pintar();
}
