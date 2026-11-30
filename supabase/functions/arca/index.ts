// Función de Supabase "arca": factura electrónica. Pedido y carga del certificado, prueba de conexión (dueño) y emitir la factura de
// una venta (cualquier usuario, con fe_permiso_emitir).
// - Quién puede: lo decide la base con fe_permiso(), llamada como el usuario (su sesión y su PIN). Solo el dueño de un negocio
//   con el módulo factura_electronica.
// - Secretos (Supabase → Edge Functions → Secrets): ARCA_CLAVE_MAESTRA (32 bytes en Base64; cifra las claves privadas y los
//   tickets) y, solo en el proyecto de pruebas, ORIGENES_EXTRA (http://localhost:5181).
// - Solo homologación (ver ../_shared/arca/soap.ts). Las claves, los tickets y los certificados nunca se escriben en los registros.
import { cifrar, descifrar, firmarCms, generarClave, generarCsr, revisarCertificado } from '../_shared/arca/cripto.ts';
import { armarTra, type Auth, FallaArca, feCondicionesIva, feConsultar, feDummy, fePuntosVenta, feSolicitar, feTabla, feUltimo, loginCms } from '../_shared/arca/soap.ts';
import { emitir, type Toma } from '../_shared/arca/emitir.ts';

class Falla extends Error {
  estado: number; hint: string;
  constructor(msg: string, estado = 400, hint = '') { super(msg); this.estado = estado; this.hint = hint; }
}
type Json = Record<string, unknown>;
interface Permiso { negocio_id: string; usuario_id: number; cuit: string | null; razon_social: string; punto_venta: number | null }
interface Certificado { id: string; cuit: string; clave: string; certificado: string | null; vence: string | null }

const origenes = () => new Set(['https://carma-soft.github.io', 'https://comercia.ar',
  ...(Deno.env.get('ORIGENES_EXTRA') || '').split(',').map(s => s.trim()).filter(Boolean)]);
const cors = (origen: string | null): Record<string, string> => ({
  'Access-Control-Allow-Origin': origen && origenes().has(origen) ? origen : 'https://carma-soft.github.io',
  'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info, x-usuario-kiosco',
  'Access-Control-Allow-Methods': 'POST, OPTIONS', 'Vary': 'Origin',
});

async function rpc<T>(funcion: string, cuerpo: Json, headers: Record<string, string>): Promise<T> {
  const r = await fetch(`${Deno.env.get('SUPABASE_URL')}/rest/v1/rpc/${funcion}`, {
    method: 'POST', headers: { 'Content-Type': 'application/json', ...headers }, body: JSON.stringify(cuerpo),
  });
  const texto = await r.text();
  // deno-lint-ignore no-explicit-any
  let datos: any = null;
  try { datos = texto ? JSON.parse(texto) : null; } catch { /* la base no devolvió JSON */ }
  if (!r.ok) throw new Falla(datos?.message || `La base respondió con un error (${r.status})`, r.status === 401 ? 401 : 403, datos?.hint || '');
  return datos as T;
}
const servicio = <T>(funcion: string, cuerpo: Json) => {
  const k = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') || '';
  return rpc<T>(funcion, cuerpo, { apikey: k, Authorization: `Bearer ${k}` });
};
function maestra(): string {
  const m = Deno.env.get('ARCA_CLAVE_MAESTRA');
  if (!m) throw new Falla('La factura electrónica todavía no está configurada (falta ARCA_CLAVE_MAESTRA en Supabase).', 503);
  return m;
}
const usoClave = (neg: string, id: string) => `clave|${neg}|${id}`;
const usoTicket = (neg: string, id: string) => `ticket|${neg}|${id}`;

// El ticket de acceso del negocio: el guardado si sirve; si no, pide uno
async function ingresar(neg: string, cuit: string): Promise<Auth> {
  const c = await servicio<Certificado | null>('fe_srv_certificado', { p_neg: neg, p_estado: 'activo' });
  if (!c?.certificado) throw new Falla('Falta cargar el certificado de ARCA');
  if (c.vence && Date.parse(c.vence) <= Date.now()) throw new Falla('El certificado de ARCA está vencido: generá un pedido nuevo');
  const t = await servicio<{ estado: string; cifrado?: string; error?: string; segundos?: number }>('fe_srv_ticket', { p_neg: neg, p_certificado: c.id });
  if (t.estado === 'vigente') return { ...JSON.parse(await descifrar(t.cifrado!, maestra(), usoTicket(neg, c.id))), cuit };
  if (t.estado === 'esperar') throw new Falla(`${t.error ? `ARCA no dio acceso: ${t.error}. ` : 'Ya se está pidiendo acceso a ARCA. '}Probá de nuevo en ${t.segundos} segundos.`, 409);
  try {
    const clave = await descifrar(c.clave, maestra(), usoClave(neg, c.id));
    const ta = await loginCms(firmarCms(armarTra('wsfe'), c.certificado, clave));
    await servicio('fe_srv_guardar_ticket', { p_neg: neg, p_certificado: c.id, p_vence: ta.vence,
      p_cifrado: await cifrar(JSON.stringify({ token: ta.token, sign: ta.sign }), maestra(), usoTicket(neg, c.id)) });
    return { token: ta.token, sign: ta.sign, cuit };
  } catch (e) {
    await servicio('fe_srv_error_ticket', { p_neg: neg, p_certificado: c.id, p_error: e instanceof FallaArca ? `${e.message} (${e.codigo})` : 'error interno' }).catch(() => {});
    throw e;
  }
}

async function generarPedido(p: Permiso, d: Json) {
  const alias = String(d.alias ?? '').trim(), cuit = String(d.cuit ?? '').replace(/\D/g, '');
  if (!/^[a-zA-Z0-9]{3,40}$/.test(alias)) throw new Falla('El nombre del certificado tiene que tener entre 3 y 40 letras o números, sin espacios');
  if (!/^\d{11}$/.test(cuit)) throw new Falla('El CUIT del certificado tiene que tener 11 números');
  const m = maestra(), id = crypto.randomUUID(), clave = await generarClave();
  const csr = generarCsr(clave, { cuit, razon: p.razon_social || alias, alias });
  await servicio('fe_srv_nuevo_pedido', { p_neg: p.negocio_id, p_usuario: p.usuario_id, p_id: id, p_alias: alias, p_cuit: cuit, p_csr: csr,
    p_clave: await cifrar(clave, m, usoClave(p.negocio_id, id)) });
  return { csr };
}

async function cargarCertificado(p: Permiso, d: Json) {
  const c = await servicio<Certificado | null>('fe_srv_certificado', { p_neg: p.negocio_id, p_estado: 'pendiente' });
  if (!c) throw new Falla('Primero generá el pedido de certificado');
  const clave = await descifrar(c.clave, maestra(), usoClave(p.negocio_id, c.id));
  let x;
  try { x = revisarCertificado(String(d.certificado ?? ''), clave, c.cuit); } catch (e) { throw new Falla((e as Error).message); }
  await servicio('fe_srv_cargar_certificado', { p_neg: p.negocio_id, p_id: c.id, p_certificado: x.pem, p_desde: x.desde, p_vence: x.vence });
  return { vence: x.vence };
}

// Emite (o termina de emitir) un comprobante. Devuelve cómo quedó.
function emitirComprobante(neg: string, id: number) {
  return emitir<Json>(id, {
    tomar: i => servicio<Toma>('fe_srv_tomar', { p_neg: neg, p_id: i }),
    numero: (i, toma, numero, fecha) => servicio('fe_srv_numero', { p_neg: neg, p_id: i, p_toma: toma, p_numero: numero, p_fecha: fecha }),
    resultado: (i, toma, estado, datos) => servicio<Json>('fe_srv_resultado', { p_neg: neg, p_id: i, p_toma: toma, p_estado: estado, p: datos }),
    comprobante: i => servicio<Json>('fe_srv_comprobante', { p_neg: neg, p_id: i }),
  }, { ingresar: cuit => ingresar(neg, cuit), ultimo: feUltimo, consultar: feConsultar, solicitar: feSolicitar });
}

// Prueba la conexión paso a paso; devuelve hasta dónde llegó, para mostrarlo en la pantalla
async function probar(p: Permiso) {
  const pasos: { paso: string; ok: boolean; detalle: string }[] = [];
  const correr = async <T>(paso: string, fn: () => Promise<T>, detalle: (r: T) => string): Promise<T | undefined> => {
    try { const r = await fn(); pasos.push({ paso, ok: true, detalle: detalle(r) }); return r; } catch (e) {
      if (!(e instanceof FallaArca || e instanceof Falla)) throw e;
      pasos.push({ paso, ok: false, detalle: e.message });
    }
  };
  await correr('Servicio de facturación', () => feDummy(), r => `aplicación ${r.app}, base ${r.base}, ingreso ${r.ingreso}`);
  if (!p.cuit) pasos.push({ paso: 'Ingreso', ok: false, detalle: 'Falta cargar el CUIT en los datos fiscales' });
  else {
    const a = await correr('Ingreso', () => ingresar(p.negocio_id, p.cuit!), () => 'ARCA aceptó el certificado');
    if (a) {
      await correr('Puntos de venta', () => fePuntosVenta(a), r => r.length ? r.map(x => `${x.numero} (${x.tipo}${x.bloqueado ? ', bloqueado' : ''}${x.baja ? ', dado de baja' : ''})`).join(', ')
        : 'ARCA no informa ninguno para este CUIT');
      await correr('Condiciones frente al IVA', () => feCondicionesIva(a), r => r.map(x => `${x.id} ${x.nombre} [${x.clases}]`).join(', '));
      for (const clase of ['A', 'B']) await correr(`Condiciones para la clase ${clase}`, () => feCondicionesIva(a, fetch, clase), r => r.map(x => `${x.id} ${x.nombre}`).join(', ') || 'ninguna');
      const tabla = await correr('Alícuotas de IVA', () => feTabla(a, 'Iva'), r => r.map(x => `${x.id} = ${x.nombre}`).join(', '));
      if (tabla) {
        const nuestras = await servicio<{ arca_id: number; nombre: string; ofrecer: boolean }[]>('fe_srv_alicuotas', {});
        const faltan = tabla.filter(x => !nuestras.some(n => n.arca_id === x.id && n.ofrecer)), sobran = nuestras.filter(n => n.ofrecer && !tabla.some(x => x.id === n.arca_id));
        pasos.push({ paso: 'Alícuotas de la app', ok: !faltan.length && !sobran.length, detalle: [faltan.length ? `ARCA tiene ${faltan.map(x => x.nombre).join(', ')} y la app no: avisá a CarMa-Soft` : '',
          sobran.length ? `la app ofrece ${sobran.map(x => x.nombre).join(', ')} y ARCA ya no: avisá a CarMa-Soft` : ''].filter(Boolean).join('. ') || 'son las mismas que en ARCA' });
      }
      await correr('Otros tributos', () => feTabla(a, 'Tributos'), r => r.map(x => `${x.id} ${x.nombre}`).join(', '));
      if (p.punto_venta) await correr('Última Factura C', () => feUltimo(a, p.punto_venta!, 11), r => `punto de venta ${p.punto_venta}: ${r}`);
      if (p.punto_venta) for (const [cual, tipo] of [['Factura A', 1], ['Factura B', 6], ['Nota de crédito A', 3], ['Nota de crédito B', 8]] as const) await correr(`Última ${cual}`, () => feUltimo(a, p.punto_venta!, tipo), r => `punto de venta ${p.punto_venta}: ${r}`);
      if (p.punto_venta) await correr('Última Nota de crédito C', () => feUltimo(a, p.punto_venta!, 13), r => `punto de venta ${p.punto_venta}: ${r}`);
    }
  }
  return { pasos };
}

Deno.serve(async req => {
  const h = cors(req.headers.get('Origin'));
  const responder = (cuerpo: unknown, estado = 200) => new Response(JSON.stringify(cuerpo), { status: estado, headers: { ...h, 'Content-Type': 'application/json' } });
  if (req.method === 'OPTIONS') return new Response('ok', { headers: h });
  if (req.method !== 'POST') return responder({ error: 'Método no permitido' }, 405);
  try {
    const comoUsuario: Record<string, string> = {
      apikey: req.headers.get('apikey') || '', Authorization: req.headers.get('Authorization') || '',
      'x-usuario-kiosco': req.headers.get('x-usuario-kiosco') || '',
    };
    if (!comoUsuario.Authorization) throw new Falla('Falta iniciar sesión', 401);
    const d: Json = await req.json().catch(() => ({}));
    if (d?.accion === 'emitir') {
      const { negocio_id } = await rpc<{ negocio_id: string }>('fe_permiso_emitir', {}, comoUsuario);
      if (!Number.isSafeInteger(d.id)) throw new Falla('Falta qué comprobante emitir');
      return responder(await emitirComprobante(negocio_id, d.id as number));
    }
    const permiso = await rpc<Permiso>('fe_permiso', {}, comoUsuario);
    if (d?.accion === 'generar_pedido') return responder(await generarPedido(permiso, d));
    if (d?.accion === 'cargar_certificado') return responder(await cargarCertificado(permiso, d));
    if (d?.accion === 'probar') return responder(await probar(permiso));
    throw new Falla('Acción desconocida');
  } catch (e) {
    if (e instanceof Falla) return responder({ error: e.message, hint: e.hint || undefined }, e.estado);
    if (e instanceof FallaArca) return responder({ error: `ARCA: ${e.message}` }, 502);
    console.error('arca', (e as Error)?.name, (e as Error)?.message);   // solo el mensaje: nunca los datos
    return responder({ error: 'No se pudo completar la operación con ARCA. Probá de nuevo en un rato.' }, 500);
  }
});
