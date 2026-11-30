// Pruebas de la emisión: un ARCA y una base de mentira, con cortes en cada lugar. Lo que se controla siempre: ARCA nunca tiene dos
// comprobantes de la misma venta, y todo lo que ARCA autorizó termina guardado con su CAE.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { type Arca, type Base, emitir, type Estado, type Toma } from './emitir.ts';
import { type Consultado, FallaArca, type PedidoCae, type RespuestaCae } from './soap.ts';

interface Comp { id: number; estado: Estado; importe: number; numero?: number; fecha?: string; toma?: string; libre: boolean; cae?: string; error?: string }
const HOY = '2027-02-01';
let hoy = HOY;

class BaseFalsa implements Base<Comp> {
  comps = new Map<number, Comp>();
  private n = 0;
  antesDeGuardar: (() => void) | null = null;
  agregar(id: number, importe = 100) { this.comps.set(id, { id, estado: 'pendiente', importe, libre: true }); }
  ver = (id: number) => this.comps.get(id)!;
  vencer() { for (const c of this.comps.values()) c.libre = true; }       // pasaron los 90 segundos
  tomar(id: number): Promise<Toma> {
    const c = this.ver(id), datos = { punto_venta: 3, tipo: 11, importe: c.importe, doc_tipo: 99, doc_nro: '0', condicion_iva: 5, hoy, cuit: '20123456786' };
    const r = (x: Partial<Toma>) => Promise.resolve({ toma: '', ...datos, ...x } as Toma);
    if (c.estado === 'autorizado' || c.estado === 'rechazado') return r({ accion: 'listo' });
    if (c.estado === 'enviando') {
      if (!c.libre) return r({ accion: 'esperar' });
    } else {
      const o = [...this.comps.values()].find(x => x.estado === 'enviando');
      if (o) return r({ accion: o.libre ? 'otro' : 'esperar', id: o.id });
      Object.assign(c, { estado: 'enviando', numero: undefined, fecha: undefined });
    }
    Object.assign(c, { libre: false, toma: `t${++this.n}` });
    return r({ accion: c.numero == null ? 'enviar' : 'recuperar', toma: c.toma, numero: c.numero, fecha: c.fecha });
  }
  private suyo(id: number, toma: string) {
    const c = this.ver(id);
    if (c.estado !== 'enviando' || c.toma !== toma) throw new Error('Otro intento tomó este comprobante');
    return c;
  }
  numero(id: number, toma: string, numero: number, fecha: string) { Object.assign(this.suyo(id, toma), { numero, fecha }); return Promise.resolve(); }
  resultado(id: number, toma: string, estado: Estado, datos: Record<string, unknown>) {
    this.antesDeGuardar?.();
    const c = this.suyo(id, toma);
    Object.assign(c, { estado, toma: undefined, libre: true, error: datos.error, cae: datos.cae });
    if (estado === 'pendiente' || estado === 'rechazado') Object.assign(c, { numero: undefined, fecha: undefined });
    return Promise.resolve(c);
  }
  comprobante(id: number) { return Promise.resolve(this.ver(id)); }
}

class ArcaFalsa implements Arca {
  pedidos: PedidoCae[] = [];
  emitidos: (PedidoCae & { cae: string })[] = [];
  falla: Partial<Record<'ingresar' | 'ultimo' | 'consultar' | 'antes' | 'despues', boolean>> = {};
  oculto = false;                                            // emitido, pero la consulta todavía no lo muestra
  responder: ((p: PedidoCae) => RespuestaCae | null) | null = null;
  private corta(k: keyof ArcaFalsa['falla']) { if (this.falla[k]) throw new FallaArca('ARCA no respondió', 'red'); }
  ingresar(cuit: string) { this.corta('ingresar'); return Promise.resolve({ token: 't', sign: 's', cuit }); }
  ultimo() { this.corta('ultimo'); return Promise.resolve(this.emitidos.length ? Math.max(...this.emitidos.map(e => e.numero)) : 0); }
  consultar(_a: unknown, _pv: number, _t: number, numero: number): Promise<Consultado | null> {
    this.corta('consultar');
    const e = this.emitidos.find(x => x.numero === numero);
    return Promise.resolve(!e || this.oculto ? null : { resultado: 'A', cae: e.cae, vence: '20270211', importe: e.importe, doc_tipo: e.doc_tipo, doc_nro: e.doc_nro, fecha: e.fecha });
  }
  async solicitar(_a: unknown, p: PedidoCae): Promise<RespuestaCae> {
    this.pedidos.push(p);
    this.corta('antes');
    const fija = this.responder?.(p);
    if (fija) return fija;
    if (p.numero !== await this.ultimo() + 1) return { resultado: 'R', cae: '', vence: '', observaciones: '', errores: [{ codigo: '10016', mensaje: 'No es el que sigue' }] };
    const cae = String(10000000000000 + p.numero);
    this.emitidos.push({ ...p, cae });
    this.corta('despues');                                   // ARCA lo autorizó, pero la respuesta no llegó
    return { resultado: 'A', cae, vence: '20270211', observaciones: '', errores: [] };
  }
}
const armar = (n = 1) => {
  const b = new BaseFalsa(), a = new ArcaFalsa();
  for (let i = 1; i <= n; i++) b.agregar(i, i * 100);
  return { b, a };
};
// Nada duplicado ni perdido
function cuadra(b: BaseFalsa, a: ArcaFalsa) {
  const auts = [...b.comps.values()].filter(c => c.estado === 'autorizado');
  assert.equal(a.emitidos.length, auts.length, 'cada emitido en ARCA está guardado, una vez');
  for (const c of auts) assert.ok(a.emitidos.some(e => e.cae === c.cae && e.numero === c.numero && e.importe === c.importe));
}

test('normal: se autoriza, y no se vuelve a emitir', async () => {
  const { b, a } = armar(2);
  assert.equal((await emitir(1, b, a)).estado, 'autorizado');
  assert.equal((await emitir(1, b, a)).cae, '10000000000001');
  assert.equal((await emitir(2, b, a)).numero, 2);
  assert.equal(a.emitidos.length, 2);
  cuadra(b, a);
});

test('se corta antes de mandar: queda pendiente, sin número', async () => {
  for (const paso of ['ingresar', 'ultimo'] as const) {
    const { b, a } = armar();
    a.falla[paso] = true;
    const c = await emitir(1, b, a);
    assert.deepEqual([c.estado, c.numero], ['pendiente', undefined]);
    a.falla = {};
    assert.equal((await emitir(1, b, a)).estado, 'autorizado');
    cuadra(b, a);
  }
});

test('ARCA lo autorizó y la respuesta se perdió: se recupera, no se duplica', async () => {
  const { b, a } = armar();
  a.falla.despues = true;
  const c = await emitir(1, b, a);
  assert.deepEqual([c.estado, c.numero], ['enviando', 1]);
  a.falla = { consultar: true };
  assert.equal((await emitir(1, b, a)).estado, 'enviando');
  a.falla = {};
  assert.equal((await emitir(1, b, a)).estado, 'autorizado');
  assert.equal(a.emitidos.length, 1);
  cuadra(b, a);
});

test('el pedido nunca llegó a ARCA: se vuelve a mandar', async () => {
  const { b, a } = armar();
  a.falla.antes = true;
  assert.equal((await emitir(1, b, a)).estado, 'enviando');
  a.falla = {};
  assert.equal((await emitir(1, b, a)).estado, 'autorizado');
  cuadra(b, a);
});

test('ARCA lo autorizó pero todavía no lo muestra: no se emite otro', async () => {
  const { b, a } = armar();
  a.falla.despues = true;
  await emitir(1, b, a);
  a.falla = {}; a.oculto = true;
  assert.equal((await emitir(1, b, a)).estado, 'enviando');
  assert.equal(a.emitidos.length, 1);
  a.oculto = false;
  assert.equal((await emitir(1, b, a)).estado, 'autorizado');
  cuadra(b, a);
});

test('uno sin terminar se resuelve antes de emitir el siguiente', async () => {
  const { b, a } = armar(2);
  a.falla.despues = true;
  await emitir(1, b, a);
  a.falla = {};
  assert.equal((await emitir(2, b, a)).estado, 'autorizado');
  assert.equal(b.ver(1).estado, 'autorizado');
  assert.deepEqual([b.ver(1).numero, b.ver(2).numero], [1, 2]);
  cuadra(b, a);
});

test('dos a la vez: el segundo espera', async () => {
  const { b, a } = armar(2);
  const r = await Promise.all([emitir(1, b, a), emitir(2, b, a), emitir(1, b, a)]);
  assert.equal(r[0].estado, 'autorizado');
  await emitir(2, b, a);
  assert.equal(a.emitidos.length, 2);
  cuadra(b, a);
});

test('un intento lento al que otro le tomó el comprobante no pisa el resultado', async () => {
  const { b, a } = armar();
  const solicitar = a.solicitar.bind(a);
  let primero = true;
  a.solicitar = async (x: unknown, p: PedidoCae) => {
    const r = await solicitar(x, p);
    if (primero) { primero = false; b.vencer(); assert.equal((await emitir(1, b, a)).estado, 'autorizado'); }
    return r;
  };
  await assert.rejects(emitir(1, b, a), /Otro intento/);
  assert.equal(a.emitidos.length, 1);
  cuadra(b, a);
});

test('el pedido de ayer llega tarde, justo cuando se repite hoy: se reconoce que es el mismo', async () => {
  const { b, a } = armar();
  a.falla.antes = true;
  await emitir(1, b, a);                                     // ayer: el pedido quedó demorado en el camino
  a.falla = {}; hoy = '2027-02-02';
  let demorado = true;
  a.responder = p => {
    if (demorado) { demorado = false; a.emitidos.push({ ...p, fecha: HOY, cae: '10000000000001' }); }
    return null;                                             // el de hoy da 10016: ese número ya está
  };
  const c = await emitir(1, b, a);
  hoy = HOY;
  assert.deepEqual([c.estado, c.numero, a.emitidos.length], ['autorizado', 1, 1]);
  cuadra(b, a);
});

test('10016: el punto de venta lo usó otro sistema', async () => {
  const { b, a } = armar();
  a.falla.antes = true;
  await emitir(1, b, a);                                     // quedó con el número 1
  a.falla = {};
  a.emitidos.push({ punto_venta: 3, tipo: 11, numero: 1, fecha: HOY, importe: 9999, doc_tipo: 99, doc_nro: '0', condicion_iva: 5, cae: '99999999999999' });
  const c = await emitir(1, b, a);
  assert.deepEqual([c.estado, c.numero], ['autorizado', 2]);
  let una = true;
  b.agregar(2, 200);
  a.responder = () => una ? (una = false, { resultado: 'R', cae: '', vence: '', observaciones: '', errores: [{ codigo: '10016', mensaje: 'x' }] }) : null;
  assert.equal((await emitir(2, b, a)).estado, 'pendiente');
  assert.equal((await emitir(2, b, a)).numero, 3);
  assert.equal(a.emitidos.length, 3);
});

test('nota de crédito: la factura asociada va también al repetir el pedido', async () => {
  const { b, a } = armar();
  const asociado = { tipo: 11, punto_venta: 3, numero: 5, fecha: HOY, cuit: '20123456786' }, tomar = b.tomar.bind(b);
  b.tomar = async (id: number) => ({ ...await tomar(id), tipo: 13, asociado });
  a.falla.antes = true;
  await emitir(1, b, a);
  a.falla = {};
  assert.equal((await emitir(1, b, a)).estado, 'autorizado');
  assert.deepEqual(a.pedidos.map(p => [p.tipo, p.asociado]), [[13, asociado], [13, asociado]]);
  cuadra(b, a);
});

test('rechazos y fallas de ARCA', async () => {
  const casos: [string, string, Estado][] = [['R', '10015', 'rechazado'], ['', '10000', 'rechazado'], ['', '501', 'enviando'], ['', '600', 'pendiente']];
  for (const [resultado, codigo, estado] of casos) {
    const { b, a } = armar();
    a.responder = () => ({ resultado, cae: '', vence: '', observaciones: '', errores: [{ codigo, mensaje: 'Motivo' }] });
    const c = await emitir(1, b, a);
    assert.deepEqual([c.estado, c.error], [estado, `Motivo (${codigo})`]);
  }
  const { b, a } = armar();
  a.responder = () => ({ resultado: 'A', cae: '', vence: '', observaciones: '', errores: [] });
  assert.equal((await emitir(1, b, a)).estado, 'enviando', 'aprobado sin CAE: no se sabe');
});
