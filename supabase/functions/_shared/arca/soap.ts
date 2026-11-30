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
// clase: 'A', 'B' o 'C'; sin clase, todas
export async function feCondicionesIva(a: Auth, pedir: Pedir = fetch, clase = '') {
  const x = sinErrores(await wsfe('FEParamGetCondicionIvaReceptor', auth(a) + (clase ? `<ar:ClaseCmp>${escXml(clase)}</ar:ClaseCmp>` : ''), pedir));
  return etiquetas(x, 'CondicionIvaReceptor').map(c => ({ id: +texto(c, 'Id'), nombre: texto(c, 'Desc'), clases: texto(c, 'Cmp_Clase') }));
}
// Las tablas de ARCA: alícuotas de IVA y otros tributos, las vigentes
export async function feTabla(a: Auth, cual: 'Iva' | 'Tributos', pedir: Pedir = fetch) {
  const x = sinErrores(await wsfe(`FEParamGetTipos${cual}`, auth(a), pedir));
  return etiquetas(x, cual === 'Iva' ? 'IvaTipo' : 'TributoTipo').map(t => ({ id: +texto(t, 'Id'), nombre: texto(t, 'Desc'), hasta: texto(t, 'FchHasta').replace(/^NULL$/i, '') })).filter(t => !t.hasta);
}
export async function feUltimo(a: Auth, puntoVenta: number, tipo: number, pedir: Pedir = fetch): Promise<number> {
  const x = sinErrores(await wsfe('FECompUltimoAutorizado', `${auth(a)}<ar:PtoVta>${puntoVenta}</ar:PtoVta><ar:CbteTipo>${tipo}</ar:CbteTipo>`, pedir));
  const n = texto(x, 'CbteNro');
  if (!/^\d+$/.test(n)) throw new FallaArca('ARCA no informó el último número autorizado', 'respuesta');
  return +n;
}

// ---------- Pedir el CAE (Factura A, B y C, y Nota de crédito C; un comprobante por pedido) ----------
// Los importes de las clases A y B (en la C el neto es el total)
export interface Importes {
  neto: number; iva_total: number; exento: number; no_gravado: number; tributos: number;
  iva: { arca_id: number; base: number; importe: number }[];
}
export interface Asociado { tipo: number; punto_venta: number; numero: number; fecha: string; cuit: string }
export interface PedidoCae {
  punto_venta: number; tipo: number; numero: number; fecha: string;   // fecha: AAAA-MM-DD
  importe: number; doc_tipo: number; doc_nro: string; condicion_iva: number;
  importes?: Importes | null;
  asociado?: Asociado | null;                                        // la factura que acredita una nota de crédito
}
export interface RespuestaCae { resultado: string; cae: string; vence: string; observaciones: string; errores: { codigo: string; mensaje: string }[] }
const imp = (n: number) => n.toFixed(2);
export function armarPedido(p: PedidoCae): string {
  if (![1, 6, 11, 13].includes(p.tipo)) throw new Error('Tipo de comprobante sin programar');
  const a = p.asociado, conIva = p.tipo === 1 || p.tipo === 6, v = p.importes ?? null;
  if (conIva !== !!v) throw new Error('Las clases A y B van con sus importes, y la C sin ellos');
  if ((p.tipo === 13) !== !!a) throw new Error('La nota de crédito va con su factura, y la factura sin asociado');
  return `<ar:FeCAEReq><ar:FeCabReq><ar:CantReg>1</ar:CantReg><ar:PtoVta>${p.punto_venta}</ar:PtoVta><ar:CbteTipo>${p.tipo}</ar:CbteTipo></ar:FeCabReq>`
    + `<ar:FeDetReq><ar:FECAEDetRequest><ar:Concepto>1</ar:Concepto><ar:DocTipo>${p.doc_tipo}</ar:DocTipo><ar:DocNro>${escXml(p.doc_nro)}</ar:DocNro>`
    + `<ar:CbteDesde>${p.numero}</ar:CbteDesde><ar:CbteHasta>${p.numero}</ar:CbteHasta><ar:CbteFch>${p.fecha.replace(/-/g, '')}</ar:CbteFch>`
    // Clase C: el neto es el total, sin IVA ni lista de alícuotas
    + `<ar:ImpTotal>${imp(p.importe)}</ar:ImpTotal><ar:ImpTotConc>${imp(v?.no_gravado ?? 0)}</ar:ImpTotConc><ar:ImpNeto>${imp(v ? v.neto : p.importe)}</ar:ImpNeto>`
    + `<ar:ImpOpEx>${imp(v?.exento ?? 0)}</ar:ImpOpEx><ar:ImpTrib>${imp(v?.tributos ?? 0)}</ar:ImpTrib><ar:ImpIVA>${imp(v?.iva_total ?? 0)}</ar:ImpIVA><ar:MonId>PES</ar:MonId><ar:MonCotiz>1</ar:MonCotiz>`
    + `<ar:CondicionIVAReceptorId>${p.condicion_iva}</ar:CondicionIVAReceptorId>`
    + (a ? `<ar:CbtesAsoc><ar:CbteAsoc><ar:Tipo>${a.tipo}</ar:Tipo><ar:PtoVta>${a.punto_venta}</ar:PtoVta><ar:Nro>${a.numero}</ar:Nro><ar:Cuit>${escXml(a.cuit)}</ar:Cuit>`
      + `<ar:CbteFch>${a.fecha.replace(/-/g, '')}</ar:CbteFch></ar:CbteAsoc></ar:CbtesAsoc>` : '')
    // Impuestos internos como tributo (4). La alícuota es informativa: ARCA controla que los importes sumen
    + (v && v.tributos > 0 ? `<ar:Tributos><ar:Tributo><ar:Id>4</ar:Id><ar:Desc>Impuestos internos</ar:Desc><ar:BaseImp>${imp(v.neto)}</ar:BaseImp>`
      + `<ar:Alic>${imp(v.neto > 0 ? Math.min(v.tributos / v.neto * 100, 999.99) : 0)}</ar:Alic><ar:Importe>${imp(v.tributos)}</ar:Importe></ar:Tributo></ar:Tributos>` : '')
    + (v?.iva.length ? `<ar:Iva>${v.iva.map(x => `<ar:AlicIva><ar:Id>${x.arca_id}</ar:Id><ar:BaseImp>${imp(x.base)}</ar:BaseImp><ar:Importe>${imp(x.importe)}</ar:Importe></ar:AlicIva>`).join('')}</ar:Iva>` : '')
    + '</ar:FECAEDetRequest></ar:FeDetReq></ar:FeCAEReq>';
}
const notas = (xml: string) => etiquetas(etiqueta(xml, 'Observaciones'), 'Obs').map(o => ({ codigo: texto(o, 'Code'), mensaje: texto(o, 'Msg') }));
export async function feSolicitar(a: Auth, p: PedidoCae, pedir: Pedir = fetch): Promise<RespuestaCae> {
  const x = await wsfe('FECAESolicitar', auth(a) + armarPedido(p), pedir), d = etiqueta(x, 'FECAEDetResponse'), obs = notas(d);
  const resultado = texto(d, 'Resultado') || texto(etiqueta(x, 'FeCabResp'), 'Resultado'), aprobado = resultado === 'A';
  return { resultado, cae: texto(d, 'CAE'), vence: texto(d, 'CAEFchVto'),
    observaciones: aprobado ? obs.map(o => `${o.mensaje} (${o.codigo})`).join('. ') : '', errores: aprobado ? [] : [...errores(x), ...obs] };
}
export interface Consultado { resultado: string; cae: string; vence: string; importe: number; doc_tipo: number; doc_nro: string; fecha: string }
// 602 = ARCA no tiene ese comprobante
export async function feConsultar(a: Auth, puntoVenta: number, tipo: number, numero: number, pedir: Pedir = fetch): Promise<Consultado | null> {
  const x = sinErrores(await wsfe('FECompConsultar', `${auth(a)}<ar:FeCompConsReq><ar:CbteTipo>${tipo}</ar:CbteTipo><ar:CbteNro>${numero}</ar:CbteNro>`
    + `<ar:PtoVta>${puntoVenta}</ar:PtoVta></ar:FeCompConsReq>`, pedir), ['602']);
  if (errores(x).some(e => e.codigo === '602')) return null;
  const r = etiqueta(x, 'ResultGet'), f = texto(r, 'CbteFch');
  if (!/^\d{8}$/.test(f)) throw new FallaArca('ARCA respondió algo que no se pudo entender al consultar el comprobante', 'respuesta');
  return { resultado: texto(r, 'Resultado'), cae: texto(r, 'CodAutorizacion'), vence: texto(r, 'FchVto'), importe: +texto(r, 'ImpTotal'),
    doc_tipo: +texto(r, 'DocTipo'), doc_nro: String(Number(texto(r, 'DocNro'))), fecha: `${f.slice(0, 4)}-${f.slice(4, 6)}-${f.slice(6)}` };
}
