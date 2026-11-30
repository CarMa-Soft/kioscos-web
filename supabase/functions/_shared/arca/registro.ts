// Factura electrónica: el registro de lo que se habla con ARCA. Envuelve el pedido HTTP y anota cada llamada con su resultado.
// Nunca guarda el ticket de acceso (token y firma), el certificado ni la clave: de lo enviado se guarda solo lo que va después de Auth, y del
// ingreso (loginCms), nada más que el resultado. Anotar no puede frenar ni cambiar la llamada: si falla, se sigue igual.
import { desXml, errores, etiqueta, etiquetas, type Pedir } from './soap.ts';

export interface Llamada {
  fecha: string; operacion: string; resultado: 'ok' | 'rechazo' | 'error' | 'sin_respuesta';
  codigo: string; mensaje: string; ms: number; enviado: string; recibido: string;
}
const TOPE = 20_000;
const texto = (xml: string, nombre: string) => desXml(etiqueta(xml, nombre)).trim();

// Qué dijo ARCA
export function interpretar(operacion: string, xml: string): Pick<Llamada, 'resultado' | 'codigo' | 'mensaje'> {
  const fault = etiqueta(xml, 'Fault');
  if (fault) return { resultado: 'error', codigo: texto(fault, 'faultcode').replace(/^[^:]*:/, ''), mensaje: texto(fault, 'faultstring') };
  const r = operacion === 'loginCms' ? etiquetas(xml, 'loginCmsReturn') : etiquetas(xml, `${operacion}Result`);
  if (!r.length) return { resultado: 'error', codigo: 'respuesta', mensaje: 'ARCA respondió algo que no se pudo entender' };
  if (operacion === 'loginCms') return { resultado: 'ok', codigo: '', mensaje: '' };
  const obs = operacion === 'FECAESolicitar' ? etiquetas(etiqueta(r[0], 'Observaciones'), 'Obs').map(o => ({ codigo: texto(o, 'Code'), mensaje: texto(o, 'Msg') })) : [];
  const e = [...errores(r[0]), ...obs], dicho = { codigo: e.map(x => x.codigo).join(', '), mensaje: e.map(x => `${x.mensaje} (${x.codigo})`).join('. ') };
  if (operacion === 'FECAESolicitar') {
    const como = texto(etiqueta(r[0], 'FECAEDetResponse'), 'Resultado') || texto(etiqueta(r[0], 'FeCabResp'), 'Resultado');
    return { ...dicho, resultado: como === 'A' ? 'ok' : como === 'R' ? 'rechazo' : 'error' };
  }
  // 602 = sin resultados (ARCA no lo tiene): no es un error
  return { ...dicho, resultado: errores(r[0]).every(x => x.codigo === '602') ? 'ok' : 'error' };
}

export function conRegistro(anotar: (l: Llamada) => void, pedir: Pedir = fetch): Pedir {
  return async (url, init) => {
    const cuerpo = String(init.body ?? ''), inicio = Date.now();
    const accion = String((init.headers as Record<string, string>)?.SOAPAction ?? '').replace(/"/g, '');
    const operacion = accion ? accion.slice(accion.lastIndexOf('/') + 1) : 'loginCms';
    const secretos = operacion === 'loginCms' ? [] : ['Token', 'Sign'].flatMap(k => etiquetas(cuerpo, k)).flatMap(s => [s, desXml(s)]).filter(Boolean);
    const limpio = (s: string) => secretos.reduce((t, x) => t.replaceAll(x, '***'), s).slice(0, TOPE);
    const guardar = (l: Pick<Llamada, 'resultado' | 'codigo' | 'mensaje'>, recibido = '') => {
      try {
        const adentro = operacion === 'loginCms' ? '' : etiqueta(cuerpo, operacion).replace(/<ar:Auth>[\s\S]*?<\/ar:Auth>/g, '');
        anotar({ fecha: new Date(inicio).toISOString(), operacion, ...l, mensaje: limpio(l.mensaje).slice(0, 2000), ms: Date.now() - inicio, enviado: limpio(adentro), recibido: limpio(recibido) });
      } catch { /* anotar no puede frenar la llamada */ }
    };
    let r: Response, xml: string;
    try { r = await pedir(url, init); xml = await r.text(); } catch (e) {
      guardar({ resultado: 'sin_respuesta', codigo: 'red', mensaje: (e as Error)?.name === 'TimeoutError' ? 'ARCA tardó demasiado en responder' : 'No se pudo conectar con ARCA' });
      throw e;
    }
    try {
      const l = interpretar(operacion, xml);
      guardar(l.codigo === 'respuesta' ? { ...l, mensaje: `${l.mensaje} (HTTP ${r.status})` } : l, operacion === 'loginCms' ? '' : (etiquetas(xml, `${operacion}Result`)[0] ?? etiqueta(xml, 'Fault')));
    } catch { /* idem */ }
    return new Response(xml, { status: r.status });
  };
}
