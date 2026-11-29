// Factura electrónica: claves, pedido de certificado (CSR), firma CMS y cifrado. Nada de esto sale de la función: la clave
// privada se genera acá, se guarda cifrada (AES-256-GCM, con la clave maestra de los secretos de Supabase) y nunca se
// devuelve al navegador ni se escribe en los registros.
// @ts-ignore node-forge no trae tipos
import forgeSinTipos from 'npm:node-forge@1.4.4';
// deno-lint-ignore no-explicit-any
const forge: any = forgeSinTipos;

const b64 = (b: Uint8Array) => btoa(Array.from(b, x => String.fromCharCode(x)).join(''));
const deB64 = (s: string): Uint8Array<ArrayBuffer> => {
  const t = atob(s), r = new Uint8Array(t.length);
  for (let i = 0; i < t.length; i++) r[i] = t.charCodeAt(i);
  return r;
};

// ---------- Cifrado de lo que se guarda en la base ----------
// uso: para qué es y de quién (por ejemplo 'clave|negocio|certificado'): lo cifrado para uno no sirve en el lugar de otro.
async function llave(maestra: string) {
  let bytes: Uint8Array<ArrayBuffer>;
  try { bytes = deB64(maestra.trim()); } catch { throw new Error('ARCA_CLAVE_MAESTRA no es Base64'); }
  if (bytes.length !== 32) throw new Error('ARCA_CLAVE_MAESTRA tiene que ser de 32 bytes en Base64');
  return await crypto.subtle.importKey('raw', bytes, 'AES-GCM', false, ['encrypt', 'decrypt']);
}
export async function cifrar(texto: string, maestra: string, uso: string): Promise<string> {
  const iv = crypto.getRandomValues(new Uint8Array(12)), e = new TextEncoder();
  const c = await crypto.subtle.encrypt({ name: 'AES-GCM', iv, additionalData: e.encode(uso) }, await llave(maestra), e.encode(texto));
  return `v1.${b64(iv)}.${b64(new Uint8Array(c))}`;
}
export async function descifrar(cifrado: string, maestra: string, uso: string): Promise<string> {
  const [v, iv, c] = cifrado.split('.');
  if (v !== 'v1' || !iv || !c) throw new Error('Lo guardado no tiene el formato esperado');
  const claro = await crypto.subtle.decrypt({ name: 'AES-GCM', iv: deB64(iv), additionalData: new TextEncoder().encode(uso) }, await llave(maestra), deB64(c));
  return new TextDecoder().decode(claro);
}

// ---------- Clave privada y pedido de certificado ----------
export async function generarClave(): Promise<string> {
  const par = await crypto.subtle.generateKey({ name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' }, true, ['sign', 'verify']);
  const der = b64(new Uint8Array(await crypto.subtle.exportKey('pkcs8', par.privateKey)));
  return `-----BEGIN PRIVATE KEY-----\n${der.match(/.{1,64}/g)!.join('\n')}\n-----END PRIVATE KEY-----\n`;
}
// Manual de WSASS: /C=AR/O=empresa/CN=sistema/serialNumber=CUIT nnnnnnnnnnn
export function generarCsr(clavePem: string, d: { cuit: string; razon: string; alias: string }): string {
  const clave = forge.pki.privateKeyFromPem(clavePem), csr = forge.pki.createCertificationRequest();
  csr.publicKey = forge.pki.setRsaPublicKey(clave.n, clave.e);
  csr.setSubject([
    { name: 'countryName', value: 'AR' },
    { name: 'organizationName', value: d.razon.slice(0, 64), valueTagClass: forge.asn1.Type.UTF8 },
    { name: 'commonName', value: d.alias },
    { type: '2.5.4.5', value: `CUIT ${d.cuit}` },
  ]);
  csr.sign(clave, forge.md.sha256.create());
  return forge.pki.certificationRequestToPem(csr).replace(/\r/g, '');
}

// ---------- Certificado ----------
export interface DatosCertificado { cuit: string; alias: string; desde: string; vence: string; pem: string }
// Revisa el certificado pegado: que sea de esta clave, de este CUIT y que esté vigente. Devuelve lo que se guarda.
export function revisarCertificado(pem: string, clavePem: string, cuit: string, ahora = new Date()): DatosCertificado {
  const bloque = String(pem).match(/-----BEGIN CERTIFICATE-----[\s\S]+?-----END CERTIFICATE-----/)?.[0];
  if (!bloque) throw new Error('Eso no es un certificado: pegá todo el texto, desde -----BEGIN CERTIFICATE----- hasta -----END CERTIFICATE-----');
  // deno-lint-ignore no-explicit-any
  let cert: any;
  try { cert = forge.pki.certificateFromPem(bloque); } catch { throw new Error('No se pudo leer el certificado: revisá que esté completo'); }
  const clave = forge.pki.privateKeyFromPem(clavePem);
  if (!cert.publicKey?.n || cert.publicKey.n.compareTo(clave.n) !== 0 || cert.publicKey.e.compareTo(clave.e) !== 0) {
    throw new Error('El certificado no corresponde al último pedido generado acá: subí a ARCA ese pedido y pegá el certificado que devuelve');
  }
  // deno-lint-ignore no-explicit-any
  const campo = (tipo: string) => String(cert.subject.attributes.find((a: any) => a.type === tipo)?.value ?? '');
  const suCuit = campo('2.5.4.5').replace(/\D/g, '');
  if (suCuit !== cuit) throw new Error(`El certificado es de otro CUIT (${suCuit || 'sin CUIT'})`);
  if (cert.validity.notAfter <= ahora) throw new Error('El certificado está vencido');
  if (cert.validity.notBefore > ahora) throw new Error('El certificado todavía no está vigente');
  return { cuit: suCuit, alias: campo('2.5.4.3'), desde: cert.validity.notBefore.toISOString(), vence: cert.validity.notAfter.toISOString(), pem: bloque.replace(/\r/g, '') + '\n' };
}

// ---------- Firma del pedido de acceso ----------
// CMS SignedData con el contenido y el certificado adentro, en Base64. SHA-256, como el ejemplo del manual del WSAA.
export function firmarCms(contenido: string, certPem: string, clavePem: string): string {
  const p7 = forge.pkcs7.createSignedData(), cert = forge.pki.certificateFromPem(certPem);
  p7.content = forge.util.createBuffer(contenido, 'utf8');
  p7.addCertificate(cert);
  p7.addSigner({
    key: forge.pki.privateKeyFromPem(clavePem), certificate: cert, digestAlgorithm: forge.pki.oids.sha256,
    authenticatedAttributes: [
      { type: forge.pki.oids.contentType, value: forge.pki.oids.data },
      { type: forge.pki.oids.messageDigest },
      { type: forge.pki.oids.signingTime, value: new Date() },
    ],
  });
  p7.sign();
  return forge.util.encode64(forge.asn1.toDer(p7.toAsn1()).getBytes());
}
