// Factura electrónica: emitir un comprobante sin duplicarlo ni perderlo. ARCA y la base entran como parámetros, para probarlo.
// El orden es lo importante: se toma el comprobante en la base (uno a la vez por punto de venta), se guarda el número, se pide
// el CAE y se guarda el resultado. Si no se sabe qué pasó, queda "enviando" y la próxima vez se consulta por ese número.
import { type Auth, type Consultado, FallaArca, type PedidoCae, type RespuestaCae } from './soap.ts';

export interface Toma extends Omit<PedidoCae, 'numero' | 'fecha'> {
  accion: 'enviar' | 'recuperar' | 'otro' | 'esperar' | 'listo';
  id?: number; toma: string; numero?: number; fecha?: string; hoy: string; cuit: string;
}
export type Estado = 'autorizado' | 'rechazado' | 'pendiente' | 'enviando';
export interface Base<C> {
  tomar(id: number): Promise<Toma>;
  numero(id: number, toma: string, numero: number, fecha: string): Promise<void>;
  resultado(id: number, toma: string, estado: Estado, datos: Record<string, unknown>): Promise<C>;
  comprobante(id: number): Promise<C>;
}
export interface Arca {
  ingresar(cuit: string): Promise<Auth>;
  ultimo(a: Auth, puntoVenta: number, tipo: number): Promise<number>;
  consultar(a: Auth, puntoVenta: number, tipo: number, numero: number): Promise<Consultado | null>;
  solicitar(a: Auth, p: PedidoCae): Promise<RespuestaCae>;
}

const dia = (aaaammdd: string) => `${aaaammdd.slice(0, 4)}-${aaaammdd.slice(4, 6)}-${aaaammdd.slice(6, 8)}`;
// ¿Lo que tiene ARCA con ese número es este comprobante?
export const esElMismo = (c: Consultado, p: PedidoCae) => c.resultado === 'A' && !!c.cae && Math.abs(c.importe - p.importe) < 0.005
  && c.doc_tipo === p.doc_tipo && c.doc_nro === String(Number(p.doc_nro)) && c.fecha === p.fecha;
const autorizado = (c: { cae: string; vence: string; observaciones?: string }) =>
  ({ cae: c.cae, cae_vence: c.vence ? dia(c.vence) : null, observaciones: c.observaciones || null });
const textoDe = (e: unknown) => e instanceof FallaArca ? `${e.message}${e.codigo && !e.message.includes(e.codigo) ? ` (${e.codigo})` : ''}` : (e as Error)?.message || 'Error';

// Emite el comprobante (y antes, si hay, el que quedó sin terminar en ese punto de venta). Devuelve cómo quedó.
export async function emitir<C>(id: number, base: Base<C>, arca: Arca): Promise<C> {
  for (let vuelta = 0; vuelta < 3; vuelta++) {
    const t = await base.tomar(id);
    if (t.accion === 'otro') { await unoTomado(t.id!, await base.tomar(t.id!), base, arca); continue; }
    if (t.accion === 'listo' || t.accion === 'esperar') break;
    return await unoTomado(id, t, base, arca);
  }
  return await base.comprobante(id);
}

async function unoTomado<C>(id: number, t: Toma, base: Base<C>, arca: Arca): Promise<C> {
  if (t.accion !== 'enviar' && t.accion !== 'recuperar') return await base.comprobante(id);
  const terminar = (estado: Estado, datos: Record<string, unknown> = {}) => base.resultado(id, t.toma, estado, datos);
  const pedido = (numero: number, fecha: string): PedidoCae => ({ punto_venta: t.punto_venta, tipo: t.tipo, importe: +t.importe, doc_tipo: t.doc_tipo, doc_nro: t.doc_nro,
    condicion_iva: t.condicion_iva, asociado: t.asociado ?? null, importes: t.importes ?? null, numero, fecha });

  let a: Auth, numero: number, fecha = t.hoy;
  try {
    a = await arca.ingresar(t.cuit);
    numero = await arca.ultimo(a, t.punto_venta, t.tipo) + 1;
    if (t.accion === 'recuperar') {
      const c = await arca.consultar(a, t.punto_venta, t.tipo, t.numero!);
      if (c && esElMismo(c, pedido(t.numero!, t.fecha!))) return await terminar('autorizado', autorizado(c));
      // ARCA no lo tiene (o ese número es de otro comprobante): se pide de nuevo con el que sigue. Si ARCA ya pasó ese número
      // pero no lo muestra, no se sabe qué pasó: no se emite otro.
      // Sin noticias del pedido anterior, se repite con su misma fecha (ARCA acepta hasta 5 días atrás): si el anterior llega tarde, se
      // reconoce que es este mismo.
      if (!c && Date.parse(t.hoy) - Date.parse(t.fecha!) <= 4 * 86400_000) fecha = t.fecha!;
      if (!c && numero > t.numero!) return await terminar('enviando', { error: `ARCA ya usó el número ${t.numero} pero todavía no lo muestra: se vuelve a consultar` });
    }
  } catch (e) {
    // sin número guardado, seguro que no se mandó; con número, no se sabe
    return await terminar(t.accion === 'recuperar' ? 'enviando' : 'pendiente', { error: textoDe(e) });
  }

  const p = pedido(numero, fecha);
  await base.numero(id, t.toma, numero, fecha);      // si falla (otro intento lo tomó), no se manda nada
  let r: RespuestaCae;
  try { r = await arca.solicitar(a, p); } catch (e) {
    return await terminar('enviando', { error: textoDe(e) });
  }
  if (r.resultado === 'A' && r.cae) return await terminar('autorizado', autorizado(r));
  const codigos = r.errores.map(x => x.codigo), error = r.errores.map(x => `${x.mensaje} (${x.codigo})`).join('. ') || 'ARCA no lo autorizó y no dijo por qué';
  // 10016: ese número no es el que sigue. Puede ser este mismo, de un intento anterior que ARCA terminó después
  if (codigos.includes('10016')) {
    try {
      const c = await arca.consultar(a, p.punto_venta, p.tipo, numero);
      if (c && esElMismo(c, p)) return await terminar('autorizado', autorizado(c));
    } catch { return await terminar('enviando', { error }); }
    return await terminar('pendiente', { error });
  }
  // fallas internas de ARCA: no se sabe; el acceso (600, 601): no se procesó
  if (codigos.some(c => ['500', '501', '502'].includes(c)) || (r.resultado !== 'R' && !codigos.length)) return await terminar('enviando', { error });
  if (codigos.some(c => ['600', '601', '602'].includes(c))) return await terminar('pendiente', { error });
  return await terminar('rechazado', { error });
}
