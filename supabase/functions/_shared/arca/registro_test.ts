// Pruebas del registro de ARCA (respuestas simuladas): deno test supabase/functions/_shared/arca
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { conRegistro, type Llamada } from './registro.ts';
import { FallaArca, feConsultar, feDummy, feSolicitar, feUltimo, loginCms } from './soap.ts';

const AUTH = { token: 'TOKENSECRETO<&>', sign: 'FIRMASECRETA', cuit: '20123456786' };
const sobre = (x: string) => `<?xml version="1.0"?><soap:Envelope xmlns:soap="http://schemas.xmlsoap.org/soap/envelope/"><soap:Body>${x}</soap:Body></soap:Envelope>`;
const P = { punto_venta: 3, tipo: 11, numero: 8, fecha: '2027-02-01', importe: 1500, doc_tipo: 99, doc_nro: '0', condicion_iva: 5 };
function anotador(xml: string | Error, estado = 200) {
  const l: Llamada[] = [];
  return { l, pedir: conRegistro(x => l.push(x), () => xml instanceof Error ? Promise.reject(xml) : Promise.resolve(new Response(xml, { status: estado }))) };
}
const sinSecretos = (l: Llamada[]) => assert.doesNotMatch(JSON.stringify(l), /SECRET|CMSFIRMADO|Token|Sign>|Auth>/);
const cae = (x: string) => sobre(`<R><FECAESolicitarResult>${x}</FECAESolicitarResult></R>`);

test('registro: CAE autorizado, con lo enviado y sin el acceso', async () => {
  const { l, pedir } = anotador(cae('<FeDetResp><FECAEDetResponse><Resultado>A</Resultado><CAE>12345678901234</CAE><Observaciones><Obs><Code>10063</Code><Msg>ojo</Msg></Obs></Observaciones></FECAEDetResponse></FeDetResp>'));
  assert.equal((await feSolicitar(AUTH, P, pedir)).cae, '12345678901234');
  assert.equal(l.length, 1);
  assert.equal(l[0].operacion, 'FECAESolicitar'); assert.equal(l[0].resultado, 'ok'); assert.equal(l[0].mensaje, 'ojo (10063)');
  assert.match(l[0].enviado, /<ar:CbteDesde>8</); assert.match(l[0].recibido, /12345678901234/);
  assert.ok(!Number.isNaN(Date.parse(l[0].fecha)));
  sinSecretos(l);
});

test('registro: rechazo con su motivo', async () => {
  const { l, pedir } = anotador(cae('<FeCabResp><Resultado>R</Resultado></FeCabResp><FeDetResp><FECAEDetResponse><Resultado>R</Resultado><Observaciones><Obs><Code>10015</Code><Msg>Documento mal</Msg></Obs></Observaciones></FECAEDetResponse></FeDetResp><Errors><Err><Code>10016</Code><Msg>N&#250;mero</Msg></Err></Errors>'));
  await feSolicitar(AUTH, P, pedir);
  assert.deepEqual([l[0].resultado, l[0].codigo, l[0].mensaje], ['rechazo', '10016, 10015', 'Número (10016). Documento mal (10015)']);
});

test('registro: si ARCA devuelve el acceso en un error, no se guarda', async () => {
  const { l, pedir } = anotador(sobre('<R><FECompUltimoAutorizadoResult><Errors><Err><Code>600</Code><Msg>No valida TOKENSECRETO&lt;&amp;&gt; FIRMASECRETA</Msg></Err></Errors></FECompUltimoAutorizadoResult></R>'));
  await assert.rejects(feUltimo(AUTH, 3, 11, pedir), FallaArca);
  assert.equal(l[0].resultado, 'error'); assert.equal(l[0].codigo, '600'); assert.match(l[0].mensaje, /No valida \*\*\*/);
  sinSecretos(l);
});

test('registro: sin comprobante (602) no es un error', async () => {
  const { l, pedir } = anotador(sobre('<R><FECompConsultarResult><Errors><Err><Code>602</Code><Msg>No existen datos</Msg></Err></Errors></FECompConsultarResult></R>'));
  assert.equal(await feConsultar(AUTH, 3, 11, 7, pedir), null);
  assert.equal(l[0].resultado, 'ok'); assert.match(l[0].enviado, /<ar:CbteNro>7</);
});

test('registro: del ingreso, solo el resultado', async () => {
  const ta = '&lt;a&gt;&lt;token&gt;TOKENSECRETO&lt;/token&gt;&lt;sign&gt;FIRMASECRETA&lt;/sign&gt;&lt;expirationTime&gt;2027-02-01T12:00:00Z&lt;/expirationTime&gt;&lt;/a&gt;';
  let x = anotador(sobre(`<r><loginCmsReturn>${ta}</loginCmsReturn></r>`));
  assert.equal((await loginCms('CMSFIRMADO', x.pedir)).token, 'TOKENSECRETO');
  assert.deepEqual([x.l[0].operacion, x.l[0].resultado, x.l[0].enviado, x.l[0].recibido], ['loginCms', 'ok', '', '']);
  sinSecretos(x.l);
  x = anotador(sobre('<soap:Fault><faultcode>ns1:cms.cert.expired</faultcode><faultstring>Certificado expirado</faultstring></soap:Fault>'), 500);
  await assert.rejects(loginCms('CMSFIRMADO', x.pedir), FallaArca);
  assert.deepEqual([x.l[0].resultado, x.l[0].codigo, x.l[0].mensaje], ['error', 'cms.cert.expired', 'Certificado expirado']);
  sinSecretos(x.l);
});

test('registro: sin respuesta, y respuestas que no se entienden', async () => {
  let x = anotador(new DOMException('x', 'TimeoutError'));
  await assert.rejects(feDummy(x.pedir), /tardó demasiado/);
  assert.deepEqual([x.l[0].resultado, x.l[0].operacion], ['sin_respuesta', 'FEDummy']); assert.match(x.l[0].mensaje, /tardó/);
  x = anotador(new TypeError('no'));
  await assert.rejects(feDummy(x.pedir), /sin conexión/);
  x = anotador('<html>mantenimiento</html>', 503);
  await assert.rejects(feDummy(x.pedir), FallaArca);
  assert.deepEqual([x.l[0].resultado, x.l[0].codigo], ['error', 'respuesta']); assert.match(x.l[0].mensaje, /HTTP 503/);
});

test('registro: si anotar falla, la llamada sale igual', async () => {
  const pedir = conRegistro(() => { throw new Error('la base no anda'); }, () => Promise.resolve(new Response(cae('<FeDetResp><FECAEDetResponse><Resultado>A</Resultado><CAE>12345678901234</CAE></FECAEDetResponse></FeDetResp>'))));
  assert.equal((await feSolicitar(AUTH, P, pedir)).resultado, 'A');
});
