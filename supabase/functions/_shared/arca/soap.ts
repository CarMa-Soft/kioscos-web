// Factura electrónica: los pedidos a ARCA (WSAA y wsfev1). SOLO HOMOLOGACIÓN: las direcciones de producción no están en el código.
export const URL_WSAA = 'https://wsaahomo.afip.gov.ar/ws/services/LoginCms';
export const URL_WSFE = 'https://wswhomo.afip.gov.ar/wsfev1/service.asmx';
const NS = 'http://ar.gov.afip.dif.FEV1/';
const ESPERA_MS = 20_000;

// codigo: el de ARCA (coe.alreadyAuthenticated, 600…) o 'red' si no se sabe si el pedido llegó
export class FallaArca extends Error {
  codigo: string;
  constructor(msg: string, codigo = '') { super(msg); this.codigo = codigo; }
}

const ENTIDADES: Record<string, string> = { lt: '<', gt: '>', quot: '"', apos: "'", amp: '&' };
const ESCAPES: Record<string, string> = { '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&apos;', '&': '&amp;' };
export const escXml = (s: unknown) => String(s ?? '').replace(/[&<>"']/g, c => ESCAPES[c]);
export const desXml = (s: string) => s.replace(/&(?:#x([0-9a-f]+)|#(\d+)|(lt|gt|quot|apos|amp));/gi, (_, h, d, n) =>
  h ? String.fromCodePoint(parseInt(h, 16)) : d ? String.fromCodePoint(+d) : ENTIDADES[n.toLowerCase()]);
// Los contenidos de una etiqueta (con o sin prefijo). Alcanza para las respuestas de ARCA: no repiten una etiqueta dentro de sí misma.
export function etiquetas(xml: string, nombre: string): string[] {
  return [...xml.matchAll(new RegExp(`<(?:[\\w.-]+:)?${nombre}(?:\\s[^>]*?)?(?:/>|>([\\s\\S]*?)</(?:[\\w.-]+:)?${nombre}\\s*>)`, 'g'))].map(m => m[1] ?? '');
}
export const etiqueta = (xml: string, nombre: string) => etiquetas(xml, nombre)[0] ?? '';
const texto = (xml: string, nombre: string) => desXml(etiqueta(xml, nombre)).trim();

export type Pedir = (url: string, init: RequestInit) => Promise<Response>;
async function soap(url: string, accion: string, cuerpo: string, pedir: Pedir): Promise<{ xml: string; estado: number }> {
  try {
    const r = await pedir(url, { method: 'POST', headers: { 'Content-Type': 'text/xml; charset=utf-8', SOAPAction: `"${accion}"` },
      body: `<?xml version="1.0" encoding="UTF-8"?><soapenv:Envelope xmlns:soapenv="http://schemas.xmlsoap.org/soap/envelope/"><soapenv:Header/><soapenv:Body>${cuerpo}</soapenv:Body></soapenv:Envelope>`,
      signal: AbortSignal.timeout(ESPERA_MS) });
    return { xml: await r.text(), estado: r.status };
  } catch (e) {
    throw new FallaArca(`ARCA no respondió (${(e as Error).name === 'TimeoutError' ? 'tardó demasiado' : 'sin conexión'})`, 'red');
  }
}

// ---------- WSAA ----------
// Sin source ni destination (los desaconseja el manual) y con la hora unos minutos atrás, por si el reloj no está igual que el de ARCA.
export function armarTra(servicio: string, ahora = new Date()): string {
  const hora = (min: number) => new Date(ahora.getTime() + min * 60_000 - 3 * 3600_000).toISOString().replace(/Z$/, '-03:00');
  return `<?xml version="1.0" encoding="UTF-8"?><loginTicketRequest version="1.0"><header><uniqueId>${Math.floor(ahora.getTime() / 1000)}</uniqueId>`
    + `<generationTime>${hora(-5)}</generationTime><expirationTime>${hora(10)}</expirationTime></header><service>${escXml(servicio)}</service></loginTicketRequest>`;
}
export async function loginCms(cms: string, pedir: Pedir = fetch): Promise<{ token: string; sign: string; vence: string }> {
  const { xml, estado } = await soap(URL_WSAA, '', `<ns:loginCms xmlns:ns="http://wsaa.view.sua.dvadac.desein.afip.gov"><ns:in0>${cms}</ns:in0></ns:loginCms>`, pedir);
  const fault = etiqueta(xml, 'Fault');
  if (fault) throw new FallaArca(texto(fault, 'faultstring') || 'ARCA rechazó el ingreso', texto(fault, 'faultcode').replace(/^[^:]*:/, ''));
  const ta = desXml(etiqueta(xml, 'loginCmsReturn'));
  const r = { token: texto(ta, 'token'), sign: texto(ta, 'sign'), vence: texto(ta, 'expirationTime') };
  if (!r.token || !r.sign || Number.isNaN(Date.parse(r.vence))) throw new FallaArca(`ARCA respondió algo que no se pudo entender (${estado})`, 'respuesta');
  return r;
}

// ---------- wsfev1 ----------
export interface Auth { token: string; sign: string; cuit: string }
async function wsfe(metodo: string, adentro: string, pedir: Pedir): Promise<string> {
  const { xml, estado } = await soap(URL_WSFE, NS + metodo, `<ar:${metodo} xmlns:ar="${NS}">${adentro}</ar:${metodo}>`, pedir);
  const fault = etiqueta(xml, 'Fault');
  if (fault) throw new FallaArca(texto(fault, 'faultstring') || `ARCA respondió con un error (${estado})`, 'soap');
  const r = etiquetas(xml, `${metodo}Result`);
  if (!r.length) throw new FallaArca(`ARCA respondió algo que no se pudo entender (${estado})`, 'respuesta');
  return r[0];
}
const auth = (a: Auth) => `<ar:Auth><ar:Token>${escXml(a.token)}</ar:Token><ar:Sign>${escXml(a.sign)}</ar:Sign><ar:Cuit>${escXml(a.cuit)}</ar:Cuit></ar:Auth>`;
export const errores = (xml: string) => etiquetas(etiqueta(xml, 'Errors'), 'Err').map(e => ({ codigo: texto(e, 'Code'), mensaje: texto(e, 'Msg') }));
function sinErrores(xml: string, salvo: string[] = []): string {
  const e = errores(xml).filter(x => !salvo.includes(x.codigo));
  if (e.length) throw new FallaArca(e.map(x => `${x.mensaje} (${x.codigo})`).join('. '), e[0].codigo);
  return xml;
}

export async function feDummy(pedir: Pedir = fetch) {
  const x = await wsfe('FEDummy', '', pedir);
  return { app: texto(x, 'AppServer'), base: texto(x, 'DbServer'), ingreso: texto(x, 'AuthServer') };
}
// 602 = sin resultados: no es un error, el CUIT no tiene puntos de venta para web services
export async function fePuntosVenta(a: Auth, pedir: Pedir = fetch) {
  const x = sinErrores(await wsfe('FEParamGetPtosVenta', auth(a), pedir), ['602']);
  return etiquetas(x, 'PtoVenta').map(p => ({ numero: +texto(p, 'Nro'), tipo: texto(p, 'EmisionTipo'), bloqueado: texto(p, 'Bloqueado') === 'S',
    baja: texto(p, 'FchBaja').replace(/^NULL$/i, '') }));
}
export async function feCondicionesIva(a: Auth, pedir: Pedir = fetch) {
  const x = sinErrores(await wsfe('FEParamGetCondicionIvaReceptor', auth(a), pedir));
  return etiquetas(x, 'CondicionIvaReceptor').map(c => ({ id: +texto(c, 'Id'), nombre: texto(c, 'Desc'), clases: texto(c, 'Cmp_Clase') }));
}
export async function feUltimo(a: Auth, puntoVenta: number, tipo: number, pedir: Pedir = fetch): Promise<number> {
  const x = sinErrores(await wsfe('FECompUltimoAutorizado', `${auth(a)}<ar:PtoVta>${puntoVenta}</ar:PtoVta><ar:CbteTipo>${tipo}</ar:CbteTipo>`, pedir));
  const n = texto(x, 'CbteNro');
  if (!/^\d+$/.test(n)) throw new FallaArca('ARCA no informó el último número autorizado', 'respuesta');
  return +n;
}
