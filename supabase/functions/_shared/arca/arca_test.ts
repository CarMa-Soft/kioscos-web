// Pruebas de las piezas de ARCA, sin llamar a ARCA (respuestas simuladas): deno test supabase/functions/_shared/arca
// Los datos son inventados y las claves se generan en cada corrida.
import assert from 'node:assert/strict';
import { test } from 'node:test';
// @ts-ignore node-forge no trae tipos
import forgeSinTipos from 'npm:node-forge@1.4.4';
import { cifrar, descifrar, firmarCms, generarClave, generarCsr, revisarCertificado } from './cripto.ts';
import { armarTra, desXml, errores, escXml, etiquetas, FallaArca, feCondicionesIva, feConsultar, feDummy, fePuntosVenta, feSolicitar, feTabla, feUltimo, loginCms, URL_WSAA, URL_WSFE } from './soap.ts';
// deno-lint-ignore no-explicit-any
const forge: any = forgeSinTipos;
const CUIT = '20123456786';
const MAESTRA = btoa('0123456789abcdef0123456789abcdef');
const AUTH = { token: 'T<&>', sign: 'S', cuit: CUIT };
const DIA = 86400_000;

const ca = forge.pki.rsa.generateKeyPair(1024);
// Un certificado de prueba, firmado por una autoridad inventada
function certificar(csrPem: string, desde = new Date(Date.now() - DIA), hasta = new Date(Date.now() + DIA)): string {
  const csr = forge.pki.certificationRequestFromPem(csrPem), c = forge.pki.createCertificate();
  c.publicKey = csr.publicKey; c.serialNumber = '01';
  c.validity.notBefore = desde; c.validity.notAfter = hasta;
  c.setSubject(csr.subject.attributes); c.setIssuer([{ name: 'commonName', value: 'CA de prueba' }]);
  c.sign(ca.privateKey, forge.md.sha256.create());
  return forge.pki.certificateToPem(c);
}
const responde = (cuerpo: string, estado = 200) => () => Promise.resolve(new Response(cuerpo, { status: estado }));
const sobre = (x: string) => `<?xml version="1.0"?><soap:Envelope xmlns:soap="http://schemas.xmlsoap.org/soap/envelope/"><soap:Body>${x}</soap:Body></soap:Envelope>`;
const conCodigo = (codigo: string, patron = /./) => (e: unknown) => e instanceof FallaArca && e.codigo === codigo && patron.test(e.message);
const clave = await generarClave();
const csr = generarCsr(clave, { cuit: CUIT, razon: 'Almacén Ñandú & Cía', alias: 'vendalia' });

test('cifrado: ida y vuelta, y atado a su uso', async () => {
  const c = await cifrar('secreto ñ', MAESTRA, 'clave|a|1');
  assert.ok(!c.includes('secreto'));
  assert.equal(await descifrar(c, MAESTRA, 'clave|a|1'), 'secreto ñ');
  assert.notEqual(c, await cifrar('secreto ñ', MAESTRA, 'clave|a|1'));
  await assert.rejects(descifrar(c, MAESTRA, 'clave|b|1'));
  await assert.rejects(descifrar(c, btoa('x'.repeat(32)), 'clave|a|1'));
  await assert.rejects(cifrar('x', btoa('corta'), 'u'), /32 bytes/);
});

test('CSR: firmado, con los datos que pide ARCA', () => {
  const r = forge.pki.certificationRequestFromPem(csr);
  assert.ok(r.verify());
  assert.equal(r.publicKey.n.bitLength(), 2048);
  // deno-lint-ignore no-explicit-any
  const s = Object.fromEntries(r.subject.attributes.map((a: any) => [a.type, a.value]));
  assert.equal(s['2.5.4.6'], 'AR');
  assert.equal(s['2.5.4.3'], 'vendalia');
  assert.equal(s['2.5.4.5'], `CUIT ${CUIT}`);
  assert.equal(forge.util.decodeUtf8(s['2.5.4.10']), 'Almacén Ñandú & Cía');   // forge no decodifica al leer
});

test('certificado: se acepta el propio y se rechazan los demás', async () => {
  const d = revisarCertificado('texto antes\n' + certificar(csr), clave, CUIT);
  assert.equal(d.cuit, CUIT);
  assert.ok(Date.parse(d.vence) > Date.now());
  assert.throws(() => revisarCertificado(certificar(csr), clave, '27000000006'), /otro CUIT/);
  assert.throws(() => revisarCertificado(csr, clave, CUIT), /no es un certificado/);
  assert.throws(() => revisarCertificado(certificar(csr, undefined, new Date(Date.now() - 2000)), clave, CUIT), /vencido/);
  assert.throws(() => revisarCertificado(certificar(csr, new Date(Date.now() + DIA / 2)), clave, CUIT), /todavía no/);
  const otra = await generarClave();
  assert.throws(() => revisarCertificado(certificar(csr), otra, CUIT), /no corresponde/);
});

test('TRA: hora argentina, con margen y sin source', () => {
  const t = armarTra('wsfe', new Date('2026-11-29T18:00:00Z'));
  assert.match(t, /<generationTime>2026-11-29T14:55:00\.000-03:00</);
  assert.match(t, /<expirationTime>2026-11-29T15:10:00\.000-03:00</);
  assert.match(t, /<service>wsfe</);
  assert.ok(!/source|destination/.test(t));
});

test('CMS: contenido y certificado adentro, y la firma verifica', () => {
  const cms = firmarCms('<hola>ñ</hola>', certificar(csr), clave);
  const p7 = forge.pkcs7.messageFromAsn1(forge.asn1.fromDer(forge.util.decode64(cms)));
  assert.equal(p7.certificates.length, 1);
  const attrs = forge.asn1.create(forge.asn1.Class.UNIVERSAL, forge.asn1.Type.SET, true, p7.rawCapture.authenticatedAttributes);
  const md = forge.md.sha256.create();
  md.update(forge.asn1.toDer(attrs).getBytes());
  assert.ok(p7.certificates[0].publicKey.verify(md.digest().getBytes(), p7.rawCapture.signature));
  assert.ok(forge.util.decode64(cms).includes(forge.util.encodeUtf8('<hola>ñ</hola>')));
});

test('login: lee el ticket y los errores', async () => {
  let pedido = '';
  const ta = escXml('<loginTicketResponse><header><expirationTime>2026-11-30T03:00:00.000-03:00</expirationTime></header><credentials><token>tok</token><sign>sig</sign></credentials></loginTicketResponse>');
  const r = await loginCms('QUJD', (u, i) => {
    assert.equal(u, URL_WSAA);
    pedido = String(i.body);
    return responde(sobre(`<loginCmsResponse><loginCmsReturn>${ta}</loginCmsReturn></loginCmsResponse>`))();
  });
  assert.deepEqual(r, { token: 'tok', sign: 'sig', vence: '2026-11-30T03:00:00.000-03:00' });
  assert.match(pedido, /:in0>QUJD</);
  const falla = sobre('<soapenv:Fault><faultcode xmlns:ns1="x">ns1:coe.alreadyAuthenticated</faultcode><faultstring>El CEE ya posee un TA valido</faultstring></soapenv:Fault>');
  await assert.rejects(loginCms('x', responde(falla, 500)), conCodigo('coe.alreadyAuthenticated', /ya posee/));
  await assert.rejects(loginCms('x', responde('<html>mantenimiento</html>', 503)), conCodigo('respuesta'));
  await assert.rejects(loginCms('x', () => Promise.reject(new TypeError('red'))), conCodigo('red'));
});

test('wsfev1: estado, puntos de venta, condiciones y último', async () => {
  assert.deepEqual(await feDummy((u, i) => {
    assert.equal(u, URL_WSFE);
    assert.equal((i.headers as Record<string, string>).SOAPAction, '"http://ar.gov.afip.dif.FEV1/FEDummy"');
    return responde(sobre('<FEDummyResponse><FEDummyResult><AppServer>OK</AppServer><DbServer>OK</DbServer><AuthServer>OK</AuthServer></FEDummyResult></FEDummyResponse>'))();
  }), { app: 'OK', base: 'OK', ingreso: 'OK' });

  const resultado = (metodo: string, x: string) => responde(sobre(`<${metodo}Response><${metodo}Result>${x}</${metodo}Result></${metodo}Response>`));
  const error = (metodo: string, c: number) => resultado(metodo, `<Errors><Err><Code>${c}</Code><Msg>Algo &amp; más</Msg></Err></Errors>`);
  let cuerpo = '';
  const puntos = '<ResultGet><PtoVenta><Nro>1</Nro><EmisionTipo>CAE</EmisionTipo><Bloqueado>N</Bloqueado><FchBaja>NULL</FchBaja></PtoVenta>'
    + '<PtoVenta><Nro>2</Nro><EmisionTipo>CAE</EmisionTipo><Bloqueado>S</Bloqueado><FchBaja>20260101</FchBaja></PtoVenta></ResultGet>';
  assert.deepEqual(await fePuntosVenta(AUTH, (_u, i) => { cuerpo = String(i.body); return resultado('FEParamGetPtosVenta', puntos)(); }),
    [{ numero: 1, tipo: 'CAE', bloqueado: false, baja: '' }, { numero: 2, tipo: 'CAE', bloqueado: true, baja: '20260101' }]);
  assert.match(cuerpo, /<ar:Token>T&lt;&amp;&gt;</);
  assert.deepEqual(await fePuntosVenta(AUTH, error('FEParamGetPtosVenta', 602)), []);
  await assert.rejects(fePuntosVenta(AUTH, error('FEParamGetPtosVenta', 600)), conCodigo('600', /^Algo & más \(600\)$/));
  assert.deepEqual(await feCondicionesIva(AUTH, resultado('FEParamGetCondicionIvaReceptor',
    '<ResultGet><CondicionIvaReceptor><Id>5</Id><Desc>Consumidor Final</Desc><Cmp_Clase>B/C/49</Cmp_Clase></CondicionIvaReceptor></ResultGet>')),
    [{ id: 5, nombre: 'Consumidor Final', clases: 'B/C/49' }]);
  const cond = (_u: string, i: RequestInit) => { cuerpo = String(i.body); return resultado('FEParamGetCondicionIvaReceptor', '<ResultGet/>')(); };
  assert.deepEqual(await feCondicionesIva(AUTH, cond, 'B'), []);
  assert.match(cuerpo, /<\/ar:Auth><ar:ClaseCmp>B<\/ar:ClaseCmp>/);
  await feCondicionesIva(AUTH, cond);
  assert.ok(!cuerpo.includes('ClaseCmp'));
  assert.deepEqual(await feTabla(AUTH, 'Iva', resultado('FEParamGetTiposIva', '<ResultGet><IvaTipo><Id>5</Id><Desc>21%</Desc><FchHasta>NULL</FchHasta></IvaTipo><IvaTipo><Id>1</Id><Desc>viejo</Desc><FchHasta>20100101</FchHasta></IvaTipo></ResultGet>')),
    [{ id: 5, nombre: '21%', hasta: '' }]);
  assert.deepEqual(await feTabla(AUTH, 'Tributos', resultado('FEParamGetTiposTributos', '<ResultGet><TributoTipo><Id>4</Id><Desc>Impuestos Internos</Desc><FchHasta>NULL</FchHasta></TributoTipo></ResultGet>')),
    [{ id: 4, nombre: 'Impuestos Internos', hasta: '' }]);
  assert.equal(await feUltimo(AUTH, 1, 11, resultado('FECompUltimoAutorizado', '<PtoVta>1</PtoVta><CbteTipo>11</CbteTipo><CbteNro>0</CbteNro>')), 0);
  await assert.rejects(feUltimo(AUTH, 1, 11, resultado('FECompUltimoAutorizado', '<PtoVta>1</PtoVta>')), conCodigo('respuesta'));
});

test('wsfev1: pedir el CAE de una Factura C', async () => {
  const p = { punto_venta: 3, tipo: 11, numero: 7, fecha: '2027-02-01', importe: 1500.5, doc_tipo: 99, doc_nro: '0', condicion_iva: 5 };
  const r = (det: string, extra = '') => responde(sobre(`<R><FECAESolicitarResult><FeCabResp><Resultado>${/>A</.test(det) ? 'A' : 'R'}</Resultado></FeCabResp><FeDetResp><FECAEDetResponse>${det}</FECAEDetResponse></FeDetResp>${extra}</FECAESolicitarResult></R>`));
  let cuerpo = '';
  const a = await feSolicitar(AUTH, p, (_u, i) => { cuerpo = String(i.body); return r('<Resultado>A</Resultado><CAE>12345678901234</CAE><CAEFchVto>20270211</CAEFchVto><Observaciones><Obs><Code>10236</Code><Msg>Ojo</Msg></Obs></Observaciones>')(); });
  assert.deepEqual(a, { resultado: 'A', cae: '12345678901234', vence: '20270211', observaciones: 'Ojo (10236)', errores: [] });
  // en el orden del WSDL, sin IVA, con la condición del receptor
  assert.match(cuerpo, /<ar:CbteDesde>7<.*<ar:CbteHasta>7<.*<ar:CbteFch>20270201<.*<ar:ImpTotal>1500\.50<.*<ar:ImpTotConc>0\.00<.*<ar:ImpNeto>1500\.50<.*<ar:ImpOpEx>0\.00<.*<ar:ImpTrib>0\.00<.*<ar:ImpIVA>0\.00<.*<ar:MonId>PES<.*<ar:MonCotiz>1<.*<ar:CondicionIVAReceptorId>5</s);
  assert.ok(!/<ar:Iva>|CbtesAsoc|FchServ/.test(cuerpo));
  const x = await feSolicitar(AUTH, p, r('<Resultado>R</Resultado><CAE></CAE><Observaciones><Obs><Code>10015</Code><Msg>Documento</Msg></Obs></Observaciones>'));
  assert.deepEqual([x.resultado, x.cae, x.errores], ['R', '', [{ codigo: '10015', mensaje: 'Documento' }]]);
  const solo = await feSolicitar(AUTH, p, responde(sobre('<R><FECAESolicitarResult><Errors><Err><Code>10000</Code><Msg>Emisor</Msg></Err></Errors></FECAESolicitarResult></R>')));
  assert.deepEqual([solo.resultado, solo.errores[0].codigo], ['', '10000']);
  await assert.rejects(feSolicitar(AUTH, { ...p, tipo: 51 }, r('')), /sin programar/);
  await assert.rejects(feSolicitar(AUTH, { ...p, tipo: 6 }, r('')), /van con sus importes/);
  // A y B: cada importe en su lugar, en el orden del WSDL
  const importes = { neto: 2000, iva_total: 315, exento: 500, no_gravado: 10, tributos: 100, iva: [{ arca_id: 4, base: 1000, importe: 105 }, { arca_id: 5, base: 1000, importe: 210 }] };
  await assert.rejects(feSolicitar(AUTH, { ...p, importes }, r('')), /van con sus importes/);
  await feSolicitar(AUTH, { ...p, tipo: 1, importe: 2925, doc_tipo: 80, doc_nro: '27000000006', condicion_iva: 1, importes }, (_u, i) => { cuerpo = String(i.body); return r('<Resultado>A</Resultado><CAE>12345678901234</CAE>')(); });
  assert.match(cuerpo, /<ar:ImpTotal>2925\.00<.*<ar:ImpTotConc>10\.00<.*<ar:ImpNeto>2000\.00<.*<ar:ImpOpEx>500\.00<.*<ar:ImpTrib>100\.00<.*<ar:ImpIVA>315\.00<.*<ar:MonId>.*<ar:CondicionIVAReceptorId>1<.*<ar:Tributos><ar:Tributo><ar:Id>4<.*<ar:BaseImp>2000\.00<.*<ar:Alic>5\.00<.*<ar:Importe>100\.00<.*<\/ar:Tributos><ar:Iva><ar:AlicIva><ar:Id>4<\/ar:Id><ar:BaseImp>1000\.00<\/ar:BaseImp><ar:Importe>105\.00<\/ar:Importe><\/ar:AlicIva><ar:AlicIva><ar:Id>5<.*<\/ar:Iva><\/ar:FECAEDetRequest>/s);
  await feSolicitar(AUTH, { ...p, tipo: 6, importe: 500, importes: { ...importes, neto: 0, iva_total: 0, no_gravado: 0, tributos: 0, iva: [] } }, (_u, i) => { cuerpo = String(i.body); return r('<Resultado>A</Resultado><CAE>12345678901234</CAE>')(); });
  assert.ok(!/<ar:Iva>|<ar:Tributos>/.test(cuerpo), 'todo exento: sin IVA ni tributos');
  // nota de crédito C: con su factura asociada, después de la condición del receptor
  const asociado = { tipo: 11, punto_venta: 3, numero: 7, fecha: '2027-01-31', cuit: CUIT };
  await feSolicitar(AUTH, { ...p, tipo: 13, numero: 1, asociado }, (_u, i) => { cuerpo = String(i.body); return r('<Resultado>A</Resultado><CAE>12345678901234</CAE><CAEFchVto>20270211</CAEFchVto>')(); });
  assert.match(cuerpo, /<ar:CbteTipo>13<.*<ar:CondicionIVAReceptorId>5<\/ar:CondicionIVAReceptorId><ar:CbtesAsoc><ar:CbteAsoc><ar:Tipo>11<\/ar:Tipo><ar:PtoVta>3<\/ar:PtoVta><ar:Nro>7<\/ar:Nro><ar:Cuit>20123456786<\/ar:Cuit><ar:CbteFch>20270131<\/ar:CbteFch><\/ar:CbteAsoc><\/ar:CbtesAsoc><\/ar:FECAEDetRequest>/s);
  await assert.rejects(feSolicitar(AUTH, { ...p, tipo: 13 }, r('')), /va con su factura/);
  await assert.rejects(feSolicitar(AUTH, { ...p, asociado }, r('')), /va con su factura/);
  // notas A y B: con su factura y sus importes, primero el asociado
  for (const tipo of [3, 8]) {
    await feSolicitar(AUTH, { ...p, tipo, importe: 2925, importes, asociado: { ...asociado, tipo: tipo - 2 } }, (_u, i) => { cuerpo = String(i.body); return r('<Resultado>A</Resultado><CAE>12345678901234</CAE>')(); });
    assert.match(cuerpo, new RegExp(`<ar:CbteTipo>${tipo}<.*<ar:ImpNeto>2000\\.00<.*<ar:CbtesAsoc>.*<ar:Tipo>${tipo - 2}<.*</ar:CbtesAsoc><ar:Tributos>.*</ar:Tributos><ar:Iva>.*</ar:Iva></ar:FECAEDetRequest>`, 's'));
    await assert.rejects(feSolicitar(AUTH, { ...p, tipo, importes }, r('')), /va con su factura/);
    await assert.rejects(feSolicitar(AUTH, { ...p, tipo, asociado }, r('')), /van con sus importes/);
  }
});

test('wsfev1: consultar un comprobante', async () => {
  const r = (x: string) => responde(sobre(`<R><FECompConsultarResult>${x}</FECompConsultarResult></R>`));
  assert.deepEqual(await feConsultar(AUTH, 3, 11, 7, r('<ResultGet><DocTipo>96</DocTipo><DocNro>12345678</DocNro><CbteFch>20270201</CbteFch><ImpTotal>1500.5</ImpTotal><Resultado>A</Resultado><CodAutorizacion>12345678901234</CodAutorizacion><FchVto>20270211</FchVto></ResultGet>')),
    { resultado: 'A', cae: '12345678901234', vence: '20270211', importe: 1500.5, doc_tipo: 96, doc_nro: '12345678', fecha: '2027-02-01' });
  assert.equal(await feConsultar(AUTH, 3, 11, 7, r('<Errors><Err><Code>602</Code><Msg>No existen datos</Msg></Err></Errors>')), null);
  await assert.rejects(feConsultar(AUTH, 3, 11, 7, r('<Errors><Err><Code>500</Code><Msg>x</Msg></Err></Errors>')), conCodigo('500'));
  await assert.rejects(feConsultar(AUTH, 3, 11, 7, r('<ResultGet/>')), conCodigo('respuesta'));
});

test('XML: entidades y etiquetas parecidas', () => {
  const s = `<a b="c">'&amp;`;
  assert.equal(desXml(escXml(s)), s);
  assert.deepEqual(etiquetas('<x:Err><Code>1</Code></x:Err><Errors/><Err a="1"/>', 'Err'), ['<Code>1</Code>', '']);
  assert.deepEqual(errores('<Errors><Err><Code>1</Code><Msg>m</Msg></Err></Errors>'), [{ codigo: '1', mensaje: 'm' }]);
});
