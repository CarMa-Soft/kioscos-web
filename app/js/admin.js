// Panel de CarMa-Soft (admin.html): los negocios, su rubro y sus módulos, suspenderlos y dar de alta uno nuevo.
// Entra con una cuenta de CarMa-Soft (Supabase Auth) que esté en plataforma_admins (se carga a mano en el editor SQL).
// Usa su propia sesión (storageKey aparte): no toca la cuenta del negocio que esté iniciada en la app en esta PC.
// La seguridad la da la base: cada función del panel controla que la cuenta esté en la lista (requiere_plataforma).
import { createClient } from 'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.118.0/+esm';
import { SUPABASE_URL, SUPABASE_KEY } from './config.js';
import { $, $$, esc, aviso, modal, confirmar } from './ui.js';
import { facturaElectronica } from './admin_fe.js';

const sb = createClient(SUPABASE_URL, SUPABASE_KEY, {
  auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: false, storageKey: 'vendalia-plataforma' },
});
const app = $('#app');
const RUBROS = { almacen: 'Kiosco / almacén', reparto: 'Venta y reparto', mayorista: 'Mayorista' };
const MODULOS = { balanza: 'Balanza', catalogo_general: 'Catálogo general', encargos: 'Encargos', envases: 'Envases', reparto: 'Reparto',
  factura_electronica: 'Factura electrónica' };
const fecha = f => f ? new Date(f).toLocaleDateString('es-AR', { day: '2-digit', month: '2-digit', year: '2-digit' }) : '—';

async function rpc(nombre, args) {
  const { data, error } = await sb.rpc(nombre, args);
  if (error) {
    const e = new Error(error.code === '42501' ? 'Esta cuenta no es de CarMa-Soft' : error.message);
    e.codigo = error.code; throw e;
  }
  return data;
}
const hacer = async fn => { try { return await fn(); } catch (e) { aviso(e.message); } };

async function iniciar() {
  const { data } = await sb.auth.getSession();
  if (!data.session) return pantallaEntrar();
  try { pintar(await rpc('plataforma_negocios'), data.session.user.email); }
  catch (e) {
    app.className = 'entrada';
    app.innerHTML = `<div class="entrada-caja"><h1>Panel de CarMa-Soft</h1><p class="aviso mal">${esc(e.message)}</p>
      <p class="muted">Entraste como ${esc(data.session.user.email)}.</p><button class="btn" id="salir">Salir</button></div>`;
    $('#salir').onclick = salir;
  }
}

function pantallaEntrar() {
  app.className = 'entrada';
  app.innerHTML = `<div class="entrada-caja"><h1>Panel de CarMa-Soft</h1>
    <p class="muted">Solo para las cuentas de CarMa-Soft. Los negocios entran por la app.</p>
    <form class="form" id="f-entrar"><label>Email<input class="input" name="email" type="email" autocomplete="username" required autofocus></label>
      <label>Contraseña<input class="input" name="clave" type="password" autocomplete="current-password" required></label>
      <button class="btn primario">Entrar</button></form></div>`;
  $('#f-entrar').onsubmit = async e => {
    e.preventDefault();
    const f = new FormData(e.target);
    const { error } = await sb.auth.signInWithPassword({ email: f.get('email'), password: f.get('clave') });
    if (error) return aviso(/invalid/i.test(error.message) ? 'Email o contraseña incorrectos' : error.message);
    iniciar();
  };
}

async function salir() { await sb.auth.signOut({ scope: 'local' }); pantallaEntrar(); }

function pintar(negocios, email) {
  app.className = 'panel-cs';
  app.innerHTML = `<div class="cabecera"><div><h2>Panel de CarMa-Soft</h2>
      <p class="muted">${negocios.length} negocio${negocios.length === 1 ? '' : 's'} · entraste como ${esc(email)}</p></div>
      <div class="acciones"><button class="btn primario" id="alta">+ Nuevo negocio</button><button class="btn" id="fe">Factura electrónica</button><button class="btn" id="salir">Salir</button></div></div>
    <p class="muted chico">Los cambios de rubro y módulos se ven en el negocio la próxima vez que abre o recarga la app.</p>
    <div class="pcs-lista">${negocios.map(n => `<div class="pcs-negocio ${n.activo ? '' : 'suspendido'}" data-id="${n.id}">
      <div class="pcs-cab"><b>${esc(n.nombre)}</b>${n.activo ? '' : ' <span class="etiqueta alerta">suspendido</span>'}
        <span class="muted chico">alta ${fecha(n.creado)} · ${n.usuarios} usuario${n.usuarios === 1 ? '' : 's'} · ${n.ventas_30} ventas en 30 días · última ${fecha(n.ultima_venta)}</span></div>
      <div class="muted chico">Dueño: ${esc(n.dueno || '—')}${n.pc ? ` · PC: ${esc(n.pc)}` : ''}</div>
      <div class="fila pcs-fila"><label>Rubro<select class="input" data-rubro>${Object.entries(RUBROS).map(([v, t]) => `<option value="${v}" ${n.rubro === v ? 'selected' : ''}>${t}</option>`).join('')}</select></label>
        <fieldset class="pcs-modulos"><legend>Módulos</legend>${Object.entries(MODULOS).map(([m, t]) => `<label class="check"><input type="checkbox" value="${m}" ${n.modulos.includes(m) ? 'checked' : ''}> ${t}</label>`).join('')}</fieldset>
        <div class="pcs-acc"><button class="btn chico" data-guardar disabled>Guardar módulos</button>
          <button class="btn chico ${n.activo ? 'peligro' : ''}" data-activo="${n.activo ? 0 : 1}">${n.activo ? 'Suspender' : 'Habilitar'}</button></div></div>
    </div>`).join('')}</div>`;
  $('#salir').onclick = salir;
  $('#alta').onclick = altaNegocio;
  $('#fe').onclick = () => hacer(() => facturaElectronica(rpc, hacer));
  $$('.pcs-negocio').forEach(el => {
    const n = negocios.find(x => x.id === el.dataset.id);
    const marcados = () => $$('.pcs-modulos input', el).filter(i => i.checked).map(i => i.value).sort();
    $$('.pcs-modulos input', el).forEach(i => i.onchange = () => { $('[data-guardar]', el).disabled = marcados().join() === [...n.modulos].sort().join(); });
    $('[data-guardar]', el).onclick = () => hacer(async () => {
      await rpc('plataforma_modulos', { p_negocio: n.id, p_modulos: marcados() });
      aviso(`Módulos de ${n.nombre} guardados`, 'ok'); iniciar();
    });
    $('[data-rubro]', el).onchange = async ev => {
      const r = ev.target.value;
      if (!await confirmar('Cambiar el rubro', `¿Pasar "${n.nombre}" a ${RUBROS[r]}? Sus módulos pasan a ser los del rubro (después se pueden ajustar).`, 'Cambiar')) {
        ev.target.value = n.rubro; return;
      }
      hacer(async () => { await rpc('plataforma_rubro', { p_negocio: n.id, p_rubro: r }); aviso(`${n.nombre}: ${RUBROS[r]}`, 'ok'); iniciar(); });
    };
    $('[data-activo]', el).onclick = async b => {
      const activo = $('[data-activo]', el).dataset.activo === '1';
      if (!activo && !await confirmar('Suspender', `¿Suspender "${n.nombre}"? Nadie del negocio va a poder entrar a la app (sus datos quedan).`, 'Suspender')) return;
      hacer(async () => { await rpc('plataforma_activo', { p_negocio: n.id, p_activo: activo }); aviso(activo ? 'Habilitado' : 'Suspendido', 'ok'); iniciar(); });
    };
  });
}

function altaNegocio() {
  const m = modal('Nuevo negocio', `<form class="form" id="f-alta">
    <p class="muted chico">Antes, creá las cuentas en Supabase → <b>Authentication → Users → Add user</b>: la del dueño y, si va a tener PC en el
      local, la de la PC (con mails reales: sirven para recuperar la contraseña).</p>
    <label>Nombre del negocio<input class="input" name="nombre" maxlength="80" required autofocus></label>
    <label>Rubro<select class="input" name="rubro">${Object.entries(RUBROS).map(([v, t]) => `<option value="${v}">${t}</option>`).join('')}</select></label>
    <div class="fila"><label class="crece">Email de la cuenta del dueño<input class="input" name="email_dueno" type="email" required></label>
      <label class="crece">Email de la cuenta de la PC <span class="muted">(opcional)</span><input class="input" name="email_pc" type="email"></label></div>
    <div class="fila"><label class="crece">Primer usuario (el dueño)<input class="input" name="usuario" maxlength="40" required placeholder="Alicia"></label>
      <label class="crece">Su PIN (4 a 8 números)<input class="input" name="pin" inputmode="numeric" pattern="[0-9]{4,8}" required></label></div>
    <div class="fila fin"><button type="button" class="btn" data-cerrar>Cancelar</button><button class="btn primario">Dar de alta</button></div></form>`, { ancho: true });
  $('#f-alta', m.el).onsubmit = e => {
    e.preventDefault();
    const p = Object.fromEntries(new FormData(e.target));
    hacer(async () => { await rpc('plataforma_alta_negocio', { p }); m.cerrar(); aviso(`${p.nombre} dado de alta`, 'ok'); iniciar(); });
  };
}

iniciar();
