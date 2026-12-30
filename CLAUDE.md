# Vendalia (versión web)

La app se llama **Vendalia** (lo que ve la gente: títulos, entrada, barra lateral, manifest; antes "Comercia", que es marca
registrada de otros en el INPI, clases 9 y 35). Los nombres internos siguen
con "kioscos" (claves de localStorage `kioscos.*`, encabezado `x-usuario-kiosco`, repo y dirección `kioscos-web`): no se
cambian, porque cada PC perdería la sesión y las ventas sin conexión pendientes.

Punto de venta web para kioscos y almacenes, para varios negocios con la misma app. Reemplaza a la app local "Kiosco"
(repo privado `CarMa-Soft/Kiosco`), que sigue siendo la referencia de las reglas del negocio: su `CLAUDE.md` describe
cada función y sus decisiones. Se migra por etapas (el plan está en los issues de ese repo).

**Este repo es público.** Todo lo que se sube (código, historial, issues, PR y comentarios) lo puede ver cualquiera.

## Estructura
| Carpeta | Qué es |
|---|---|
| `app/` | La app: HTML, CSS y módulos JS, sin compilar. Se publica tal cual en GitHub Pages. |
| `app/js/config.js` | Dirección del proyecto de Supabase y su clave pública (publishable). |
| `app/js/base.js` | Conexión con Supabase: `sb` (cliente), `llamar(funcion, args)`, el token del usuario con PIN y la traducción de errores. Toda la app habla con la base desde acá. |
| `app/js/app.js` | Arranque: entrar con la cuenta, elegir usuario y PIN, menú de secciones y rutas (`#/inicio`, `#/vender`, `#/caja`…; abre siempre en Hoy). Cada sección es `pantallaX(vista, ctx)`. **Menú** (`menuPorGrupos`): en la PC, barra a la izquierda fija al bajar, que se colapsa a solo íconos con « / » (cada PC lo recuerda en `localStorage` `menu-colapsado`); en el celular (hasta 800 px), barra arriba con ☰. Cada entrada de `SECCIONES` tiene `ico` y `grupo` (`dia`, `mercaderia`, `numeros`, `admin`): bloques sin título separados por una línea, `admin` (Usuarios y Ajustes) a continuación de los demás, los vacíos no se muestran; el bloque del usuario va abajo de todo, en un recuadro aparte; Vender destacado en verde. Abajo, el bloque del usuario: Ayuda, nombre y rol, Cambiar mi PIN (solo el empleado; `cambiarMiPin` de usuarios.js) y Cambiar de usuario. En el celular, el alto de la barra va a `--alto-barra` (`seguirAltoBarra`): lo usan `scroll-padding-top` y los paneles fijos. **Teclado** (`teclasDelMenu`): con el foco en el menú, ↑ ↓ (con vuelta; al pasar por una sección se muestra su pantalla, `mostrarAlPasar`, y el foco sigue en el menú), Inicio/Fin y Ctrl + → (a la pantalla: su primer campo, `enfocarPantalla`); Enter abre la sección y el foco queda en el menú. El atajo para ir al menú (`irAlMenu`) es la config `atajo_menu` del negocio (Ctrl + ← de fábrica; desde base 64 ya no se cambia en Ajustes; se puede elegir Ctrl + ←, no Ctrl + →; `teclado.js`: `atajoDe`, `esAtajo`, `problemaAtajo` controla que no choque con F1–F3, Alt + número, las del navegador ni una tecla sola). Foco visible: `:focus-visible` con anillo verde en toda la app. |
| `app/manifest.webmanifest`, `app/sw.js`, `app/img/` | Para instalar la app (ícono y ventana propia). El service worker **guarda una copia de la app** para abrirla sin internet (ver "Ventas sin conexión"); se registra en app.js con https (y en localhost, para probar). El botón "Instalar la app" del menú aparece con `beforeinstallprompt` (Chrome/Edge). |
| `app/js/ui.js` | Utilidades de pantalla: `$`, `esc`, `plata`, `numero` (acepta coma decimal), `aviso`, `correr`, `modal`, `confirmar`. |
| Bienvenida | Mientras la app arranca, `#bienvenida` (index.html) muestra el logo con el toldo que se enciende raya por raya y, ni bien llega, el nombre del negocio. `quitarBienvenida()` (app.js) la saca con un fundido apenas hay algo para mostrar (cuenta, elegir usuario, error o la primera sección): no agrega espera. Con "entrar sin PIN" sigue hasta que aparece Hoy. |
| Pantallas de entrada | Cuenta, elegir usuario y PIN, y "sin negocio" usan `marcoEntrada` (app.js): fondo verde como la bienvenida, tarjeta al centro con el logo (del negocio o de la app, `img/icon-192.png`) y "Powered by Car-Ma Soft". Usuarios en filas con su inicial; PIN grande con teclado numérico (`[data-tecla]`; se oculta con "entrar sin PIN"). Clase `.entrada` (no `.caja-sola`, que sigue para celu.html). |
| Nombre y logo | La app se llama **Gestión de ventas** (título, manifest, bienvenida, entrada); la pestaña dice "Gestión de ventas · negocio". Logo propio: Ajustes → Logo del negocio (achicado a 256 px, webp, < 60 KB, config `logo` como `data:image/…`); se ve en la barra, al elegir el usuario y en la bienvenida. Cada PC recuerda nombre y logo (localStorage `marca`) y `bienvenida.js` (script común, no módulo) los pone apenas se dibuja la bienvenida. `ctx.cambiarLogo` lo actualiza en la barra sin recargar. |
| Pantallas más vivas | Mientras carga, `mostrarSeccion` (app.js) pone un esqueleto gris (`.esqueleto`) y la pantalla entra con un fundido (`#vista.entrando`). Las tarjetas de resumen que llevan al detalle usan `tarjeta(el, accion)` de ui.js (clic, Enter o espacio). Todo respeta `prefers-reduced-motion`. |
| `app/js/catalogo.js` | Catálogo de productos en el navegador (ver abajo). |
| `app/js/vender.js`, `caja.js`, `productos.js`, `usuarios.js` | Las secciones. |
| `supabase/migrations/` | Cambios de la base, en orden. Se aplican solos al unirse a `main`. |
| `supabase/config.toml` | Configuración de la CLI de Supabase (solo para uso local). |
| `tests/` | Pruebas de la base en SQL (`NN_tema.sql`), con `pruebas.ok(...)` y `pruebas.falla(sql, patrón, qué)`. |
| `.github/workflows/` | `pages.yml` publica `app/`; `base.yml` aplica las migraciones; `pruebas.yml` corre `tests/` en cada PR. |
| `tools/servidor.js` | Servidor local: `node tools/servidor.js` → http://localhost:5180 |

## Seguridad (no negociable)
- **Claves:** en el código solo pueden ir la dirección del proyecto y la clave *publishable*. La clave secreta,
  la `service_role`, la contraseña de la base, la cadena de conexión y la clave de IA van solo en los secretos de
  GitHub Actions o de Supabase. Nunca en archivos, commits, issues ni en el chat. GitHub frena los push con claves.
- **Datos:** nunca subir datos reales (de un negocio o de la app local), ni exportaciones de la base. Las pruebas usan datos inventados.
- **La seguridad está en la base, no en las pantallas:** cualquiera puede leer el JS. Cada tabla tiene RLS
  (Supabase la activa sola en las tablas nuevas) y sus reglas. Las tablas nuevas **no** se exponen solas a la API:
  hay que dar los permisos (`grant`) a propósito, solo lo necesario.
- **Varios negocios:** cada tabla con datos de un negocio lleva `negocio_id` y reglas que solo dejan ver y tocar lo
  del propio negocio. Cada tabla nueva suma su prueba automática de que un negocio no ve lo de otro.
- **Funciones:** las operaciones que tocan varias tablas son funciones SQL atómicas que controlan el negocio y el rol
  antes de tocar algo. Siempre con `set search_path = ''` y nombres completos (`public.tabla`). Postgres deja
  ejecutar cualquier función a todos: cada función nueva lleva `revoke all ... from public` y `grant execute` solo a
  quien la necesita. `security definer` solo si hace falta, y entonces con controles explícitos.
- **Lo que no tiene que ver un empleado** (costos, márgenes, reportes) sale solo por funciones que controlan el rol.
- **Conversaciones sensibles** (precios, clientes, problemas de seguridad sin corregir) van en los issues del repo
  privado `CarMa-Soft/Kiosco`, no acá. Una falla de seguridad se avisa por "Report a vulnerability", no en un issue.
- **Scripts externos:** solo de `cdn.jsdelivr.net` y con la versión exacta (ej. `@supabase/supabase-js@2.118.0`).
  `app/index.html` tiene una Content-Security-Policy: si se agrega otro origen, hay que sumarlo ahí a propósito.

## Base de datos
- **Por ahora hay un solo proyecto** ("Comercia", antes "Kioscos y Almacenes"; plan Free, región São Paulo): es desarrollo y producción
  a la vez. Una migración unida a `main` se aplica ahí enseguida. Antes del primer negocio real: plan Pro y un proyecto
  aparte para pruebas.
- **Migraciones:** un archivo nuevo por cambio en `supabase/migrations/`, con nombre `AAAAMMDDHHMMSS_descripcion.sql`
  (`supabase migration new descripcion` lo crea). **Nunca editar una migración ya unida a `main`**: se agrega otra. Si
  dos ramas agregan migraciones, el segundo en unir revisa que la suya tenga una fecha posterior a las de `main`.
- `base.yml` las aplica al unir a `main` (primero muestra cuáles con `--dry-run`). Usa el secreto `SUPABASE_DB_URL`.
- `estado_app()` devuelve la versión de la base (`base`): subirla cuando la app necesite saber que hay un cambio.
- **Pruebas:** `pruebas.yml` corre en cada PR (es obligatoria para unir) en una **base propia y temporal**: levanta un Postgres
  de Supabase en GitHub (`supabase db start`, la CLI oficial con Docker), que aplica **todas las migraciones desde cero**, y corre
  `tests/*.sql` en una transacción; después se descarta. **No toca la base de los negocios** (antes corrían sobre ella y una migración
  que cambiaba una tabla la dejaba bloqueada unos minutos; dos PR a la vez chocaban). No usa secretos. Simulan cuentas y usuarios con
  `pruebas.como(cuenta, token)`. Cada archivo arranca con `set local role authenticated;` y termina con `reset role;`
  (si no, corre como dueño de la base y los controles de permisos no prueban nada). Los archivos corren en orden en la
  misma transacción: cada uno puede usar lo que armaron los anteriores. Un PR no se une si las pruebas fallan. Cada función o tabla nueva suma sus pruebas,
  incluida la de que otro negocio no la ve ni la toca.

## Cuentas, negocios y usuarios (etapa 2)
- **Cuentas** (Supabase Auth, email y contraseña), en `miembros`: la del dueño (`dueno`) y la de la PC del local
  (`local`). Cada cuenta es de un solo negocio. **El registro libre está desactivado**: las cuentas las crea CarMa-Soft.
- **Usuarios** (`usuarios`, como en la app local): personas con PIN de 4 a 8 números, rol `admin` (Dueño) o `empleado`.
  En la PC se entra una vez con la cuenta; después cada uno elige su nombre y pone su PIN (`iniciar_usuario`).
  5 PIN incorrectos seguidos bloquean a ese usuario 5 minutos.
  **¿Olvidaste tu PIN?** (pantalla del PIN, solo usuarios Dueño): pide el email y la contraseña de la **cuenta del dueño** (`miembros.rol = dueno`,
  no la de la PC), la inicia aparte solo para esa llamada (`llamarComoDueno` de base.js: otro cliente, sin persistir ni token de usuario)
  y llama a `restablecer_pin(p_usuario_id, p_pin)` (desbloquea y cierra las otras sesiones de ese usuario). tests/35.
  Muestra la pista del email del dueño a medias (`pista_cuenta_dueno()`, con la cuenta de la PC; tests/36).
  **¿Olvidaste la contraseña?** (pantalla de la cuenta y "¿Olvidaste tu PIN?"): `mandarRecuperacion(email)` (base.js, cliente aparte, flujo
  implicit) manda el mail de Supabase con un enlace a `recuperar.html` + `recuperar.js`: conexión propia que no se guarda (no toca la
  cuenta de la PC), elige la contraseña nueva (`updateUser`) y cierra. **En Supabase → Authentication → URL Configuration → Redirect URLs
  tiene que estar `https://carma-soft.github.io/kioscos-web/recuperar.html`** (si no, el enlace no vuelve a la app). Site URL:
  `https://carma-soft.github.io/kioscos-web/`. (El dominio `comercia.ar` se registró y se dejó sin usar: la dirección definitiva
  se decide junto con el nombre.)
  **Un solo usuario:** no se elige el nombre, va directo al PIN. Si además el dueño activó **Entrar sin PIN** (Usuarios; config
  `entrar_sin_pin`), al abrir la app entra solo (`iniciar_usuario` con PIN vacío; la base lo acepta solo si `entra_sin_pin`: la config
  activada, un único usuario activo y que sea dueño; con un segundo usuario se vuelve a pedir). Después de "Cambiar de usuario" no entra
  solo: muestra "Entrar como …" (y "Salir de la cuenta de esta PC"). Pruebas: tests/27.
- **Sesión del usuario:** `iniciar_usuario` devuelve un token (vence a las 16 horas) que la app manda en el encabezado
  `x-usuario-kiosco` en cada pedido (`base.js`). Solo vale con la misma cuenta y el mismo negocio.
- **Controles para las funciones:** `requiere_negocio()`, `requiere_usuario()`, `requiere_admin()` (cortan con el error
  para mostrar) y `mi_negocio()`, `usuario_actual_id()`, `es_admin()` (para reglas y condiciones). Un error con
  `hint = 'sesion'` hace que la app vuelva a pedir usuario y PIN.
- **Ninguna tabla se expone directo:** la app lee y escribe solo con funciones (`datos_inicio`, `listar_usuarios`,
  `guardar_usuario`, `cambiar_mi_pin`, `guardar_config`, `cerrar_usuario`).
- **Negocio suspendido:** `negocios.activo = false` corta el acceso a todas sus cuentas sin borrar nada.
- **Alta de un negocio** (la hace CarMa-Soft, nunca la app):
  1. Supabase → Authentication → Users → Add user, con **Auto Confirm User**: la cuenta del dueño y la de la PC del local.
     Las contraseñas las elige quien crea la cuenta y se las da al cliente; no se escriben en ningún otro lado.
  2. SQL Editor: `select public.admin_alta_negocio('Nombre', 'email.dueno', 'email.local', 'Nombre del dueño', 'PIN');`
     (el email del local puede ser `null`). Crea el negocio, sus cuentas y el primer usuario Dueño.

## Productos, caja y ventas (etapa 3)
- **Referencias compuestas:** las tablas con datos de un negocio tienen `unique (id, negocio_id)` y se referencian con
  `foreign key (x_id, negocio_id)`: la base no deja apuntar a un registro de otro negocio.
- **Catálogo en el navegador** (`catalogo.js`): se guarda en `localStorage` por negocio, **sin costos** (la PC la usan
  los empleados), y se actualiza con `catalogo(p_desde)`, que trae solo lo que cambió (también los dados de baja, para
  sacarlos). Cada cambio de un producto toca `productos.actualizado` (trigger). Así cada escaneo responde sin ir a internet.
  Los costos los ve solo el dueño, en Productos, pedidos a la base cada vez.
- **Venta** (`registrar_venta`): el precio sale de la base, nunca de la pantalla. Cada intento de cobro lleva una
  `clave` (uuid) que genera la pantalla: si se corta la conexión y se reintenta, la base devuelve la venta ya
  registrada (`repetida: true`) en lugar de registrarla otra vez. Las ventas se numeran por negocio.
  Los pagos (varias formas) tienen que sumar el total y van a la caja del turno.
- **Turnos:** uno abierto por negocio. Vende y carga movimientos quien lo abrió (o el dueño); lo cierra quien lo abrió
  (o el dueño). Las funciones que mueven plata o stock bloquean la fila del negocio (`for update`) para no cruzarse.
  **Abrir la caja desde Vender:** con la caja cerrada, Vender muestra "Abrir la caja" (y Cobrar también la abre; la venta en curso
  se mantiene). `abrirCaja(estado, alAbrir)` de caja.js. `estado_caja()` con la caja cerrada trae `queda_anterior` (contado − retiro
  del último turno cerrado), que se propone como efectivo inicial (también en Caja). Pruebas: tests/28.
- **Anular** (solo dueño): devuelve el stock y saca la plata de la caja del turno abierto.
- **Productos:** un producto con movimientos (`producto_con_movimientos`: ventas, devoluciones, compras, devoluciones a
  proveedor, entradas y salidas, ajustes de stock; no cuentan "Stock inicial" ni "Corrección desde la ficha") no se borra:
  `eliminar_producto` lo da de baja (`activo = false`). La ficha también tiene "Activo"; los dados de baja no están en el
  catálogo de Vender y se ven en Productos → "Ver dados de baja" (`productos_de_baja`), para volver a activarlos.
- **Botón rápido** (`favorito`): aparece en Vender como acceso rápido, en orden alfabético; los primeros 9 con Alt + número.
- **Impresión** (`impresion.js`): tickets de 58 mm de venta, devolución (con firma del cliente) y cierre de caja, con
  los datos de Ajustes (`config.negocio`: nombre, CUIT, dirección, teléfono, pie) y `config.ticket`
  (`preguntar` | `siempre` | `nunca`). Se arma en `#print-area` y `@media print` esconde el resto. Siempre pasa por la
  ventana de impresión: imprimir directo (Chrome con `--kiosk-printing`, con un instalador para Windows, PR #119) se probó y se sacó
  por engorroso de configurar en cada PC.
  Ancho del papel: `config.papel` (`58` | `76`, por defecto 58). Con 76 el ticket lleva `.p76` (59 mm de ancho, empezando a 9 mm del borde, unos 8 mm al final que terminan en un puntito (el driver borra el blanco final), letra más
  grande, para comanderas de matriz de puntos como la Epson TM-U220) y `#print-area:has(.p76)` usa la página con nombre
  `@page t76` (76 mm). Ojo: el servidor de prueba local saca la CSP; las imágenes elegidas con `blob:` necesitan `img-src blob:`.
- **Versión** (`version.js`): al publicar, `pages.yml` pone el commit en `VERSION`, agrega `?v=<commit>` al CSS y a
  todos los imports de JS (por eso los imports locales tienen que ser `from './archivo.js'`, con comillas simples) y
  escribe `version.json`. Cada 2 minutos la app lo compara y, si cambió, ofrece "Actualizar" (no recarga sola).

## Devoluciones de venta (etapa 4d)
- Desde el detalle de la venta (Caja), `devolver_venta(venta, items [{ id del renglón, cantidad, vuelve_stock }], forma, motivo, autorización)`:
  **DV-0001** (`devoluciones` / `devolucion_items`, numeración propia por negocio). Reintegro = importe del renglón ×
  total / subtotal de la venta (con descuento y recargos); si vuelve todo lo que quedaba, justo lo que falta.
  Forma: una forma de pago (sale de la caja del turno) o `Fiado` (a la cuenta del cliente; no hace falta turno).
  Lo que no vuelve al stock (roto, vencido) queda como pérdida. El empleado necesita la autorización del dueño
  (el mismo permiso de un solo uso de `autorizar_dueno`; la ventana es `pedirAutorizacion` en `ui.js`).
- `venta_json` trae `devuelto` por renglón, `devoluciones` y `devuelto` total. **Anular** una venta con devoluciones
  anula solo lo que quedó: el stock no devuelto y la plata que quedaba, repartida entre los pagos.

## Inicio y Reportes (etapa 4e)
- **Gráficos** (`graficos.js`): `columnas(filas)` arma columnas con cartelito de detalle (mouse, dedo o teclado) y `activarGraficos(raiz, alClic)`
  les pone la altura (desde JS, por la CSP) y la acción al tocar. `contar(el, valor)` hace subir los números de Hoy. Hoy: `inicio().por_hora`
  (`[{hora, total, tickets}]`, tests/32) → "Hoy, hora por hora". Reportes: por día (cada día del período; tocar uno abre ese día) y por hora,
  y las tarjetas comparan con el período anterior del mismo largo (`anterior()`: ayer, los 7 días anteriores, los mismos días del mes pasado…).
- **Recorrido de bienvenida** (`recorrido.js`, solo el dueño): 7 pasos con un dibujo SVG (en los colores de la app, sin capturas) y
  dos o tres líneas, "Siguiente"/"Anterior" (y flechas), puntos, "Ir ahí" (abre esa pantalla y deja abajo a la derecha el cartel "Recorrido N de 7 · Seguir · ✕", que sigue en el paso siguiente) y "Saltear". Sale solo una vez: `recorridoPrimeraVez`
  (app.js, al entrar) si la config `recorrido_visto` no es true, y la guarda al cerrarlo. Después, en Ayuda: "▶ Ver el recorrido".
  (`inicio().arranque` quedó de los "primeros pasos" que se sacaron de Hoy; no se usa.)
- **⚖️ Diferencias de stock** (tercera solapa, `reporte_diferencias(desde, hasta)`, solo dueño, tests/66): lo que cambió el stock sin venta ni
  compra, al costo guardado en cada comprobante y sin los anulados: faltante y sobrante de los AJ (recuentos y ajustes, `recuento_items.costo`),
  salidas RE y entradas RI (`remito_items.costo`) y lo devuelto que no volvió al stock (como `reporte()`). `merma` = −suma (faltante − sobrante +
  salidas − entradas + devoluciones) y su % de `costo_vendido`; compara la merma con el período anterior (`comparar(..., alReves)`: subir es rojo).
  `por_motivo` (con el tipo), `por_producto` (200, primero lo que más se perdió, con `veces`), `por_categoria`, `por_usuario` y `comprobantes`
  (300; se abren con `verRecuento`, `verRemito` o, la devolución, `verVenta` de su venta).
- `inicio()`: ventas de hoy, últimas ventas, caja y fiado pendiente. El empleado ve solo sus ventas y no la ganancia.
- Hoy (`inicio.js`) suma, solo para el dueño, "A pagar a proveedores (7 días)" (`vencimientos(hoy + 7)`, roja si hay algo
  vencido; "ver vencimientos" abre `vencimientosModal` de proveedores.js) y "Productos para reponer" (del catálogo del
  navegador; "ver cuáles" usa `verParaReponer()` de productos.js, que deja puesto ese filtro). Tarjetas en filas de tres.
- `reporte(desde, hasta)` (solo dueño, días inclusive, hasta 400): ventas, costo, devoluciones y pérdidas, por día,
  hora, forma, vendedor, categoría y producto, descuentos y recargos, autorizaciones, mercadería valorizada y fiado.
- **Solapas** (`reportes.js`): **💲 Plata** (`reporte`, `reporte_promos`: lo de antes; "Productos que más plata dejaron" sin cantidades) y
  **📦 Mercadería** (`reporte_mercaderia(desde, hasta, sin_dias)`, solo dueño, tests/60), con el mismo período; cada PC recuerda la última
  (localStorage `reportes-solapa`). Mercadería: unidades y kilos por separado (solo renglones con producto, sin Varios; menos devoluciones),
  productos distintos, artículos por venta (lo pesado cuenta 1), **más vendidos** (hasta 2000: por día, stock y `dias_stock` = stock ÷ venta
  diaria; con stock mínimo, categoría, proveedor habitual, marca y código para los filtros; primero los por unidad) y **sin movimiento** (activos, con stock, no a revisar, creados hace más de N días y sin ventas en los
  últimos N = 30/60/90; no sigue el período; hasta 300 con su última venta y el valor al costo).
  En la pantalla, Más vendidos se ordena por columna (`ordenMV`, clic en el título; días de stock de menos a más la primera vez) y el chip
  "Se acaban en 7 días" (`PRONTO`) filtra; los días van enteros (hacia abajo, `diasEnteros`: texto, color y chip usan el mismo número) con
  `etiqueta` roja hasta 3 y amarilla hasta 7. Filtros (`fMV`): buscador (nombre, marca, código), categoría, proveedor habitual y marca (agrupada
  sin mayúsculas ni acentos), con "Sin …"; tildes "Bajo el mínimo" (`bajoMinimo`: mínimo > 0 y stock ≤ mínimo, como Pedidos; el mínimo
  se ve debajo del stock) y "Mostrar dados de baja" (ocultos de fábrica); las opciones salen de lo vendido en el período, siguen puestos al cambiar de período (si ya no
  está, se suelta) y con alguno puesto se ven todos (sin el corte de 50). Ordenar y filtrar repintan solo la tabla. Los 30/60/90 van al lado del título "Sin movimiento" y piden de nuevo el reporte, pero repintan solo
  esa tarjeta y su lista (la pantalla no salta); la tarjeta lleva a la lista.
- Mismas cuentas que la app local: las devoluciones se restan **en la fecha de la devolución** (las de ventas anuladas
  no); el costo recupera lo que volvió al stock (lo roto queda como pérdida); el descuento general y los recargos se
  reparten entre los renglones (importe × total / subtotal). Los días son de la hora local del negocio
  (`zona_horaria`, config; por defecto Argentina).

## Proveedores y compras (etapa 5a)
- **Cuenta del proveedor:** pantalla dentro de Proveedores (como la ficha del cliente, `subpantalla`): tarjetas Cuenta, Próximo
  vencimiento (o "Vencido desde") y Plazo y visita; facturas pendientes y movimientos. Pagar, ajustar y editar, en ventanas chicas.
- Todo solo el dueño. `proveedores` (CUIT validado con `cuit_valido`, único por negocio; `plazo` en días),
  `producto_proveedores` (proveedores de cada producto con su último costo), `productos.proveedor_id` (habitual).
- `registrar_compra(p)`: suma stock (movimiento "Compra a …"), actualiza el costo (si es > 0) y el precio si viene
  `precio_nuevo`, deja al proveedor como habitual si no tenía y guarda su último costo. `total` de la factura opcional
  (si no, la suma). Con `pagar_caja` sale de la caja del turno; con proveedor y sin caja, queda a cuenta.
- **Cuenta del proveedor** (`cc_prov`): monto > 0 suma deuda (`compra`, `ajuste`), < 0 la baja (`pago`, `ajuste`).
  Una compra pagada con la caja agrega su pago en el momento. `pagar_proveedor` (de la caja o aparte),
  `ajuste_proveedor` (saldo inicial o corrección, sin plata), `anular_mov_proveedor` (pagos y ajustes; al revés).
- `anular_compra`: saca el stock, devuelve a la caja lo pagado con ella y saca de la cuenta lo que dejó la compra
  (lo pagado aparte queda a favor). No cambia costos ni precios. Un proveedor con compras no se borra.
- Pendiente (5c): devolución a proveedor.

## Factura pendiente, vencimientos y aplicación de pagos (etapa 5b)
- **Factura pendiente** (`registrar_compra` con `factura_pendiente`): suma el stock; el número va a `compras.remito`.
  `cargar_factura_compra` pone número, fechas, costos y precios **sin mover el stock**; el renglón guarda
  `costo_remito`; el costo del producto (y el último costo del proveedor) cambia solo si es su compra más reciente.
  Si el total cambió, la diferencia va a la cuenta del proveedor como `ajuste` con `compra_id` (la caja no se toca).
- **Fechas:** `fecha_factura` (por defecto hoy; sin factura, null) y `vencimiento` (por defecto fecha + `plazo` del
  proveedor; sin factura, se estima desde hoy). `compras.fecha` es cuándo se registró. `cc_prov.vencimiento` para
  un ajuste que suma (saldo inicial).
- **Aplicación** (`aplicaciones_prov`): qué parte de cada crédito (pago, nota de crédito) cubre cada deuda (compra
  o ajuste que suma). `deudas_proveedor` / `creditos_proveedor` calculan pendiente y libre. **Siempre: pendiente − libre
  = saldo** (las pruebas lo controlan con `pruebas.cuadra`). `pagar_proveedor(..., p_aplicaciones)`,
  `aplicar_proveedor` (lo que está a cuenta, sin plata). Pagada con la caja: su pago queda aplicado a esa compra.
  Anular un pago o ajuste borra sus aplicaciones; anular una compra borra las suyas y las de sus créditos; si la factura
  vino por menos, `recortar_aplicaciones` libera lo pagado de más. Al instalar la etapa, los pagos que ya había se
  aplicaron una sola vez (`aplicar_automatico`).
- **Vencimientos** (`vencimientos(hasta)`): qué hay que pagar hasta una fecha, por proveedor, con lo vencido.

## Balanza, cierre por billetes y turnos anteriores (etapa 4c)
- **Etiquetas de balanza** (Ajustes → Balanza: activa, prefijo, tipo `peso` | `importe` | `importe_centavos`):
  EAN-13 = prefijo + PLU (hasta el dígito 7) + 5 dígitos de valor + verificador. Las lee `vender.js` con el catálogo
  (`porCodigoDeBalanza`; el producto tiene que ser por kilo y tener su PLU). Si trae el importe, el renglón lo manda
  (`items[].importe`) y `registrar_venta` lo acepta solo si coincide con kilos × precio dentro del redondeo de medio
  gramo: no sirve para cobrar menos. Cambiar los kilos o el precio del renglón descarta el importe de la etiqueta.
- **Cierre por billetes** (`cerrar_turno` con `p_billetes` = `{ "valor": cantidad }` y `p_otros`): el contado lo calcula
  la base; queda en `turnos.billetes`. Con `p_registrar_ajuste`, el faltante o sobrante queda como movimiento de caja
  (`caja.ajuste = true`); el esperado guardado no cambia. Los valores de billetes se editan en Ajustes (`guardar_ajustes_caja`).
- **Contar billetes con − y +** (botones al lado de cada cantidad) y una barra contra lo esperado (verde justo, amarilla falta, azul sobra).
- **Cierre poniendo el total:** la ventana de cierre tiene "Poner el total" / "Contar billete por billete" (cada PC recuerda en
  localStorage `cierre-modo`; de fábrica, billetes si hay valores cargados). Con el total va `p_contado` (sin `p_billetes`).
- (Ajustes ya no tiene "Descargar mis datos": se sacó a pedido del usuario. Quedó en la base `ventas_periodo` + tests/31, sin uso.)
- **Errores entendibles:** `traducir` (base.js) pasa a castellano los de Postgres sin traducir (timeout, texto largo, número
  inválido, check, clave foránea) y los de programación (TypeError…) a "Algo falló en la app… recargá con ↻" (F5 no recarga en las pantallas de carga) (el detalle, en la
  consola). app.js avisa igual los TypeError/ReferenceError que se escapan (`unhandledrejection`).
- **Turnos anteriores** (`turnos_anteriores`, `turno(id)`): el dueño ve todos; el empleado, los suyos.

## Cobro: descuentos, recargos y autorización (etapa 4b)
- Cuenta (la misma en `vender.js` y en `registrar_venta`; la que vale es la de la base): subtotal = renglones con su
  precio cobrado; base = subtotal − descuento general; cada pago `{ forma, base }` lleva su recargo
  (`pct_recargo`, redondeado a pesos enteros) y su monto = base + recargo; total = base + recargos.
  Con dos medios, lo que se escribe en el primero es lo que paga con ese medio (con recargo) y el resto va al segundo.
- El precio de un renglón se puede cambiar para esa venta (`items[].precio`); si es menor al de lista cuenta como
  descuento (`descuento_renglones`). Efectivo nunca lleva recargo; Fiado puede.
- **Tope del empleado** (`tope_descuento`, por defecto 10%): descuentos manuales en % de lo que valía a precio de lista.
  Por encima, `registrar_venta` corta con `hint = 'autorizacion'`; la pantalla pide el PIN de un dueño con
  `autorizar_dueno` (mismo bloqueo de 5 intentos que el ingreso), que da un permiso de un solo uso (5 minutos, de esa
  cuenta y ese usuario) y la venta lo consume (`p_autorizacion`). Queda `ventas.autorizo_id`. El PIN nunca viaja con la venta.
- Ajustes (solo dueño, `guardar_ajustes_cobro`): formas de pago (Efectivo siempre primero; Fiado no se lista), recargos y tope.
  `estado_caja()` los devuelve (`formas_pago`, `recargos`, `tope_descuento`).

## Clientes y fiado (etapa 4a)

**Nombre: "Cuenta corriente"** (desde base 69). En pantalla, tickets, PDF, reportes y ayuda se dice "Cuenta corriente"; la forma de pago guardada sigue siendo **'Fiado'** (ventas, cola sin conexión, recargos, formas que se facturan, promociones, comparaciones en la base) y no se cambia. Todo lo que muestra una forma de pago pasa por `formaVisible(f)` (ui.js). Los mensajes de la base que dicen "fiado" los traduce `traducir()` (base.js); el cobro a un cliente entra a la caja como "Cobro cuenta corriente — <cliente>" (`cobrar_cliente`, migración 20270223120000, que también renombró los cobros anteriores). Los nombres internos (`fiado_pendiente`, `ICO.fiado`, `e.fiado`) quedan como están.
- **Ficha del cliente** (`formCliente` de clientes.js, en dos columnas como en GScom): nombre o razón social, DNI o CUIT, teléfono
  (WhatsApp), email, dirección, localidad, condición frente al IVA, fiado, plazo y notas. **Es el único lugar de los datos fiscales**
  del cliente, con los **códigos de ARCA** (los de la factura electrónica): `doc_tipo` 96 DNI / 80 CUIT (sale del largo; el CUIT se
  controla con su verificador, `es_cuit`), `documento` (solo números), `condicion_iva` 5 consumidor final (de entrada), 6 monotributo,
  1 responsable inscripto, 4 exento, 13, 15, 16 (`IVA` en clientes.js); distinta de 5 pide CUIT. La factura los toma con
  `cliente_fiscal(id)` → `{ doc_tipo, doc_nro, condicion_iva, nombre, domicilio }` (la forma de `fe_cliente`; domicilio = dirección y localidad). `guardar_cliente` actualiza los datos nuevos solo si vienen (otras
  pantallas guardan el cliente sin ellos). Elegir un cliente en Reparto (`elegirCliente`: recorrido, pedidos, hoja de ruta) tiene
  **+ Nuevo cliente**: lo da de alta ahí mismo (con lo buscado como nombre o teléfono) y queda elegido. tests/55.
- Cuenta del cliente en `cc`: monto > 0 suma deuda (`cargo` por compra fiada, `ajuste`), < 0 la baja (`pago`, `ajuste`).
  Saldo = suma (positivo = debe). `Fiado` es una forma de pago más en `registrar_venta` (con `p_cliente_id`): va a la
  cuenta, no a la caja. Si el cliente tiene límite y lo pasaría, la base corta con `hint = 'limite'` y no registra nada;
  la pantalla pregunta y reintenta con `p_forzar_limite`.
- Cualquier usuario crea clientes y cobra (`cobrar_cliente`, entra a la caja del turno); el límite, los ajustes
  (`ajuste_cliente`, deuda anterior o corrección, sin plata) y las bajas los hace el dueño. Un cliente con saldo no se borra.
- Anular una venta fiada descuenta lo fiado de la cuenta; el turno hace falta solo si hubo pagos que pasaron por la caja.
- **Aplicación de pagos** (como en proveedores; `aplicaciones_cli`): las deudas son cada venta fiada (su importe = suma de sus
  movimientos en `cc`: el cargo menos lo que restaron su anulación o sus devoluciones a la cuenta) y cada ajuste que suma sin venta;
  los créditos, los pagos y los ajustes que restan (y el exceso de una venta si se devolvió a la cuenta más de lo fiado).
  `deudas_cliente` / `creditos_cliente` calculan pendiente y libre: **siempre pendiente − a favor = saldo** (`pruebas.cuadra_cli`).
  `cobrar_cliente(..., p_aplicaciones)` (`[{venta_id | deuda_id, monto}]`; sin él, a lo que vence primero; lo que sobra queda a favor)
  y `aplicar_cliente` (lo que está a favor, sin plata). El disparador `cc_aplicar` (cada movimiento de `cc` que no es un pago)
  recorta lo aplicado de más y aplica lo que está a favor, así `registrar_venta`, `anular_venta` y `devolver_venta` no saben nada de esto.
- **Vencimiento:** fecha de la venta + `clientes.plazo` (solo el dueño lo cambia, en la ficha del cliente; null = config
  `plazo_clientes`, 30 de fábrica; Ajustes ya no lo muestra). **Por mes:** con `clientes.vence_dia` (1 a 28), lo comprado en cada mes
  vence ese día del mes siguiente (tests/34). Se calcula al mostrarlo. `cuenta_cliente` trae `pendientes`, `pagadas` (con `pagada`, las últimas 100) y `a_favor`.
- **Uso del límite:** con límite de fiado, una barra en la lista y en la ficha (`usoLimite`: verde, amarilla desde 70%, roja al pasarlo).
- **Lista y estado de cuenta:** `clientes()` trae también `deuda_desde` (la compra pendiente más vieja), `vence` (el vencimiento más
  próximo) y `ultimo` (último movimiento); la lista se ordena por nombre, "debe desde", límite o saldo (clic en el título).
  La **ficha** es una pantalla dentro de Clientes (no una ventana): `subpantalla(volver)` de ui.js hace que "← Clientes", "atrás"
  y Esc vuelvan a la lista como estaba; las acciones (cobrar, editar, ajuste) siguen en ventanas chicas.
  **Movimientos por período** (cliente y proveedor): `tablaMovimientos` de `periodo.js` (chips Hoy … Este año, Todo y "Elegir fechas";
  de fábrica Todo; cada sección recuerda el suyo al pasar de una ficha a otra). Se filtran en el navegador: `cuenta_cliente` y
  `cuenta_proveedor` traen todos los movimientos, así el saldo de cada renglón es el real; abajo, "Saldo anterior" y los totales del
  período. Las fechas de estas listas y de la ficha de stock llevan el año (`fechaAnio` de ui.js). En las dos fichas los botones van
  siempre abajo del nombre (`.cf-cabecera`) y "📋 Ver movimientos" baja hasta la lista (`irAMovimientos`). **📄 PDF** (al lado de los chips,
  `movimientos_pdf.js`): lo que se ve, del más viejo al más nuevo, con saldo anterior, totales y saldo al cierre; los anulados del proveedor
  en gris con "(anulado)". La tilde "Con el detalle de cada compra" (`estado.detalle`) pide cada venta o compra (`venta` / `compra`, de a 6)
  y lista sus productos. Aparte del "📄 Estado de cuenta" del cliente (lo que debe hoy), que no cambió.
  La ficha saca el **estado de cuenta** en PDF (jsPDF, con los productos de cada compra, `llamar('venta')`) o arma el texto para
  **WhatsApp** (`telefonoWhatsApp` de ui.js, también lo usa Pedidos: saca el 0 y el 15). Como el Fichero de GSCom.

## Versión de prueba (/prueba/)
- **https://carma-soft.github.io/kioscos-web/prueba/** publica la versión del **PR abierto** (el último que se actualizó; si no hay, la de
  main), con una cinta naranja "VERSIÓN DE PRUEBA". Se prueba ahí, **con el Negocio de prueba**, antes de decir "Unilo": los negocios
  siguen en la raíz con main. `pages.yml` siempre corre en main (el entorno github-pages solo deja main) y trae el PR con git;
  `prueba-pr.yml` lo dispara cuando un PR se abre, cambia o se cierra (`gh workflow run pages.yml -f pr=N`). Solo PR hacia `main`. Con varios PR abiertos,
  se elige cuál con "Run workflow" en "Publicar la app" y el número.
- **Ojo:** /prueba/ usa la **misma base**: lo nuevo de una migración recién existe al unir. Las pantallas que dependen de ella se prueban
  con el backend falso (local) y, ya unidas, en el Negocio de prueba. No abrir /prueba/ en la PC de un negocio (comparte la sesión del navegador).

## Copia de seguridad (.github/workflows/copia.yml)
- Todas las noches (4 h de Argentina, y a mano con "Run workflow"): `pg_dump` de `public` (toda la app y los datos de todos los
  negocios) y de los datos de `auth.users`, `auth.identities` y `supabase_migrations.schema_migrations`. Se cifra con **gpg AES-256** con
  la clave del secreto **`BACKUP_CLAVE`** y se guarda 30 días como artifact de la acción. **El repositorio es público: nunca se guarda
  nada sin cifrar.** Sin la clave la copia no sirve: guardarla en un lugar seguro fuera de GitHub (si se pierde, no hay forma de abrirlas).
- **Recuperar:** Actions → "Copia de seguridad" → la corrida del día → bajar el artifact (zip) y descomprimirlo. En Git Bash:
  `gpg --decrypt copia-AAAA-MM-DD.tar.gz.gpg > copia.tar.gz` (pide la clave) y `tar -xzf copia.tar.gz` → `public.dump`, `cuentas.dump`,
  `fecha.txt`. Lo más seguro es restaurar en un **proyecto nuevo** de Supabase: `pg_restore --no-owner --no-privileges -d "<url nueva>" public.dump`
  y `pg_restore --data-only -d "<url nueva>" cuentas.dump`; después se apunta `app/js/config.js` al proyecto nuevo. Para ver un dato puntual
  alcanza con `pg_restore -f datos.sql public.dump` (lo pasa a texto).

## Forma de trabajo
- **Nunca commitear ni hacer push directo a `main`** (GitHub lo impide). Todo va en una rama y entra por pull request.
  Cada uno une sus propios PR sin esperar la aprobación del otro (regla "Proteger main": 0 aprobaciones), pero **solo
  con las pruebas de la base en verde**: el control `probar` es obligatorio y nadie lo puede saltear. Como la base es
  desarrollo y producción a la vez, lo que se une se aplica enseguida: si hay dudas, pedirle al otro que revise igual.
- PR en español. Si resuelve un issue, la primera línea es `Closes #N` (o `Closes CarMa-Soft/Kiosco#N` si el issue es del repo privado).
- Las ramas se borran solas al unir el PR.
- Commits con el email privado de GitHub (`…@users.noreply.github.com`), no el personal: `git config user.email` en este repo.
- GitHub CLI en Windows: `"C:\Program Files\GitHub CLI\gh.exe"`.
- Avisarse antes de tocar la misma función de la base o el mismo archivo a la vez.

## Devolución a proveedor (etapa 5c)
- `devoluciones_compra` (DP-0001 por negocio) y `devolucion_compra_items`; se devuelve desde el detalle de la compra,
  hasta lo que queda de cada renglón (`devuelto_compra_item`). Siempre sale el stock (movimiento "Devolución a …").
- `devolver_compra(p)`: `{compra_id, items[{id, cantidad}], total?, forma, motivo}`. Importe = costo × cantidad si no
  viene `total` (el proveedor puede acreditar otro monto). `forma`: `Cuenta` (con proveedor: `cc_prov` tipo
  `devolucion`, < 0, aplicada sola a esa compra), una forma de pago (devolvió la plata: `devolucion` + `reintegro`
  con `par_id` que se compensan, y entra a la caja del turno) o `Sin reintegro` (solo sin proveedor).
- `creditos_proveedor` incluye las devoluciones a cuenta. `compra_json` trae `devuelto` por renglón, el total
  `devuelto` y la lista `devoluciones`.
- `anular_compra` con devoluciones anula solo lo que quedó: stock restante, y a la caja vuelve lo pagado menos lo
  que el proveedor ya devolvió en plata.

## Entradas y salidas de mercadería (etapa 6)
- Pantalla `remitos.js` (menú "Entradas y salidas", solo dueño). Por dentro se llaman "remitos": tablas `remitos`
  (tipo `ingreso`/`egreso`, numeradas por negocio y tipo: RI-0001 / RE-0001) y `remito_items` (con costo y stock antes/después).
- `registrar_remito(p)`: `{tipo, motivo, notas, items[{producto_id, cantidad}]}`; el mismo producto dos veces se suma.
  Mueve el stock (movimiento "Entrada RI-0001 — motivo") y devuelve `stock_negativo` con lo que quedó debajo de cero.
- `anular_remito(id)`: el movimiento al revés. `remitos(p_tipo)` (últimas 300) y `remito(id)`. La pantalla pide
  `remitos(null)` (los dos tipos) y filtra Entradas / Salidas y el buscador ahí mismo; las tarjetas cuentan el mes sin las anuladas.
- Motivos (base 64): ya no se editan en Ajustes. `motivos_remito()` = los de fábrica + los que el negocio usó en `remitos` o tenía en
  la config `motivos_remito` (sin "Ajuste de inventario…"), con "Otro" al final. En la pantalla, "＋ Otro motivo…" deja escribir uno
  nuevo (`registrar_remito` acepta cualquier texto). `guardar_motivos_remito` queda sin uso. Ajustar stock (ficha de stock) es solo para
  corregir el número: Conteo, Error de carga u Otro; su ventana lleva a una Salida con el producto (`salidaDe(p)` de remitos.js).
  Las devoluciones no van acá: se hacen desde la venta o la compra.

## Aumentos masivos de precios (etapa 7)
- Botón "Aumento de precios" en Productos. `aumento_masivo(p)`: `{alcance: ids|categoria|proveedor|todos, ids, categoria_id,
  proveedor_id, modo: pct|monto, valor, costo, redondear, descripcion, simular}`. Solo productos activos; por proveedor
  cuenta el habitual y los de `producto_proveedores`. Con `simular` devuelve `{cantidad, ejemplos}` sin cambiar nada
  (la vista previa de la pantalla). Nada baja de cero (`valor_aumentado`).
- Redondeo hacia arriba a múltiplos de config `redondeo` (10 de fábrica, 0 = sin redondeo): `guardar_redondeo` en Ajustes.
- `aumentos` / `aumento_cambios` guardan antes y después. `deshacer_aumento(id)` vuelve al antes solo los productos que no
  cambiaron después (`{revertidos, saltados}`). `aumentos()`: los últimos 15.

## Cargar compra desde la factura, con IA (etapa 8a)
- Compras → "Cargar desde factura" (`facturas.js`): PDF o hasta 5 fotos (se achican en el navegador), o un .json ya leído.
- La lee la **función de Supabase** `supabase/functions/leer-factura` (Deno, SDK `npm:@anthropic-ai/sdk`, modelo
  `claude-opus-5-5`, salida con esquema JSON, igual que la app local). La clave está en Supabase → Edge Functions → Secrets
  (`ANTHROPIC_API_KEY`): nunca en el navegador, el repo ni el chat. `verify_jwt = false` en config.toml: el permiso lo da
  la base con `permiso_lectura_ia()` (llamada con los encabezados del usuario: su sesión y `x-usuario-kiosco`; solo dueño,
  hasta 60 lecturas por día por negocio). El consumo se anota en `lecturas_ia` con `anotar_lectura_ia` (solo `service_role`).
  `uso_ia()` lo muestra en Ajustes. En el navegador: `funcion(nombre, cuerpo)` de base.js.
- Se publica con `.github/workflows/funciones.yml` al cambiar `supabase/functions/**` en main (secreto `SUPABASE_ACCESS_TOKEN`).
  En cada PR, `pruebas.yml` corre `deno check` de las funciones.
- `preparar_factura(p)`: reconoce el proveedor (elegido, por CUIT o por la primera palabra del nombre) y cada renglón (por código
  de barras, por el código del proveedor o por cómo lo describe, en `producto_proveedores`); si no, hasta 5 parecidos (`palabras`).
  Trae `margen` (config, 40 de fábrica; Ajustes → Precios) y `redondeo` para proponer el precio de los nuevos.
- `registrar_compra_factura(p)`: crea el proveedor y los productos nuevos, pone el código de barras al que no tenía, recuerda
  código, descripción y unidades por unidad facturada de cada producto de ese proveedor, y llama a `registrar_compra`.
- **Factura leída** (lo que devuelve la IA y acepta un .json): `{ proveedor: {nombre, cuit}, comprobante, fecha (AAAA-MM-DD),
  vencimiento ("" si no trae), items: [{ codigo, codigo_barras, descripcion, cantidad, unidad: unidad|bulto|kg,
  unidades_por_bulto, precio_unitario, bonificacion, importe (sin IVA), alicuota_iva, precio_sugerido }], descuento_global,
  otros_cargos, subtotal, iva, percepciones, total, observaciones }`.
- La lectura con IA está en `supabase/functions/_shared/lectura.ts` (la usan leer-factura y subir-factura).

## Factura desde el celular (etapa 8b)
- En Cargar desde factura → "Desde el celular": `crear_subida_celular()` da un código (48 hex, vence a los 15 minutos, una
  factura; la base guarda solo su sha256 en `subidas_celular`). La PC lo muestra como QR de `celu.html#código` (QR dibujado
  en canvas con qrcode-generator de jsDelivr) y consulta `estado_subida_celular(id)` cada 2 s; cuando está `lista` entrega
  `{factura, uso}` una sola vez. Cerrar la ventana llama a `cancelar_subida_celular`.
- `celu.html` + `celu.js`: sin sesión ni supabase-js; achica las fotos (hasta 5) y las manda a la función `subir-factura`
  (`verify_jwt = false`), que con la clave de servicio usa `revisar_subida_celular`, `tomar_subida_celular` (pasa a leyendo,
  controla el límite de 60 por día) y `terminar_subida_celular` (lista, o error para volver a mandar). No hace falta el mismo WiFi.
- `funciones.yml` publica todas las funciones; `pages.yml` marca la versión en todas las páginas (`app/*.html`).

## Recepción de mercadería (depósito; base 76, tests/77)
- Sección "📥 Recibir mercadería" (`recepcion.js`, `#/recepcion`): quien recibe elige el proveedor (o escribe quién lo trajo), pone el remito, escanea y
  cuenta (unidades, bultos o 2b), y marca lo roto. Al confirmar **entra el stock** y queda una **compra con factura pendiente** (`compras.recepcion` no null).
- **Quién puede:** el dueño siempre; el empleado según la config `recibe_empleado` (Ajustes → Recepción de mercadería; sin elegir, solo en el rubro
  mayorista). Lo controla `puede_recibir()` / `requiere_recibir()`; en la pantalla, `puedeRecibir` (una sección con `si` en SECCIONES).
  **El empleado no ve costos:** `recepciones()` y `recibir_mercaderia` devuelven `recepcion_json`, sin costos ni totales.
- `recibir_mercaderia(p)`: con `clave` (repetida, devuelve la misma). Si ese remito del proveedor ya se recibió devuelve `{repetido}` sin anotar nada
  (`forzar` lo anota igual). `compras.recepcion`: `rotos` y `no_cargados` (no entran al stock), `proveedor` (escrito a mano) y `corregida`.
- **Costo estimado:** el último de ese proveedor o el del producto; no cambia el costo del producto. Lo fija `cargar_factura_compra` (que, si no
  había deuda porque nada tenía costo, la anota recién ahí).
- **El dueño** la ve en Compras (📥 recepción, con rotos, falta cargar) y, mientras falte la factura y no haya devoluciones, "Corregir lo recibido"
  (`corregir_recepcion`: `items` es cómo queda entera; ajusta stock y cuenta por la diferencia, guarda lo que se había contado y permite asignar el proveedor).
- Lo que se está contando queda en el aparato (localStorage `kioscos.recepcion.<negocio>.<usuario>`) hasta confirmar; confirmar necesita internet.
- **Contra el pedido** (base 77, tests/78): si ese proveedor tiene pedidos esperando, hay que elegir cuál es o "Ninguno: vino sin pedido".
  `recepciones()` dice qué pedidos hay, sin cantidades; `comparar_pedido` las da (sin costos) y la pantalla la llama recién al terminar de contar.
- **Contra la factura** (base 78, tests/79): "Agregar factura" (`agregarFactura`) pide lo facturado y el costo de cada renglón, y muestra la diferencia
  con lo que entró y cuánto cambió el costo. `compra_items.facturado` (null = lo mismo que entró) y `compras.factura_extra` (lo que facturan y no
  entró: no es un renglón de la compra). El stock no cambia. **La deuda es el total de la factura.**
- **Reclamos** (`reclamos_compra`, uno pendiente por compra): `guardar_reclamo` lo anota sin tocar la cuenta; `resolver_reclamo` con la nota de
  crédito agrega un `ajuste` negativo con `compra_id` (y `recortar_aplicaciones`: si ya estaba pagada, queda a favor), o con 0 lo cierra sin acreditar;
  `reabrir_reclamo` lo deshace. En Compras, el filtro "Reclamos" aparece si hay alguno pendiente. El total de la compra y los reportes no descuentan la nota.
- **Factura leída sobre una compra que ya entró** (base 79, tests/80): en `facturas.js`, si el proveedor tiene compras con factura pendiente hay que
  contestar "¿Esta mercadería ya entró?" para guardar. Con una elegida llama a `completar_compra_factura(p)` (no a `registrar_compra_factura`): junta los renglones
  del mismo producto, lo que no está en la factura queda `facturado` 0, `no_llego` va a `factura_extra`, `entro` (llegó y no estaba en Productos) se suma con
  `corregir_recepcion`, y termina en `cargar_factura_compra`. `producto_de_factura` (interna) reconoce o crea el producto en las dos cargas.
- Pendiente: vencimientos de la mercadería, solo si hace falta.

## Pedidos a proveedores
- Sección "Pedidos" (después de Compras, solo dueño, `pedidos.js`). `pedidos()` arma un pedido por proveedor con los
  productos activos con `stock <= greatest(stock_min, 0)`: el proveedor es el habitual del producto o, si no tiene, el de su
  última compra (`producto_proveedores`); si no, "Sin proveedor". Trae la cantidad propuesta (`cantidad_propuesta`: hasta el
  doble del mínimo; sin mínimo, lo que falta para tener 1; enteras salvo por kilo), el último costo de ese proveedor y su código.
- `pedido_items` guarda solo lo que se cambió: `cantidad` (`pedido_cantidad`, null = la propuesta) y `pendiente`
  (`pedido_pendiente`: quitado del pedido → "Pendientes de pedir", de donde vuelve con un botón). `pedido_proveedor` deja al
  proveedor elegido como habitual del producto. Al cargar una compra, un trigger en `compra_items` borra lo guardado de esos
  productos; `pedidos()` limpia lo de productos que ya no hace falta pedir.
- **Pedidos enviados** (base 77, tests/78): "Marcar como enviado" (`enviar_pedido`, con `clave`) guarda el pedido en `pedidos_compra` /
  `pedido_compra_items`. `compras.pedido_id` vincula una compra o recepción (opcional, del mismo proveedor; `vincular_pedido` desde Compras).
  Lo recibido **no se guarda**: `renglones_pedido_compra` lo calcula de las compras vinculadas no anuladas (lo roto no cuenta). Estados: abierto,
  completo (calculado), cerrado (lo que falta no viene) y anulado (solo si no llegó nada): `estado_pedido_enviado`.
- Lo que falta de los abiertos está `en_camino` y `pedidos()` lo suma al stock: no se propone de nuevo.
- Exportar cada pedido: PDF (jsPDF + jspdf-autotable de jsDelivr), Excel (.xlsx armado a mano y comprimido con fflate: la
  librería write-excel-file usa workers, que la política de seguridad bloquearía) y WhatsApp (`wa.me` con el teléfono del
  proveedor pasado a 549…; si no tiene, se elige el contacto). Los precios de referencia van en el PDF y el Excel solo si se tilda.
- `pages.yml` marca la versión en todas las hojas de estilo (`css/*.css`), no solo en app.css.

## Escanear con la cámara del celular
- `escaner.js`: `botonCamara(input)` agrega 📷 junto a un campo de escanear, solo donde el navegador trae `BarcodeDetector`
  (Chrome en Android; no en Windows ni en Safari de iPhone, donde el botón no aparece). Cada código leído se pone en el
  campo y se dispara un `keydown` Enter (sin burbujear), así cada pantalla lo procesa con su propio manejo del lector.
  El mismo código dos veces seguidas no se suma solo (con el pulso la cámara lo pierde y lo vuelve a ver): para otra
  unidad de lo mismo está el botón +1; la ventana muestra el nombre del último leído (`describir`). Si lo leído abre una ventana (alta rápida, peso), la cámara se cierra sola. Un código vale con dos lecturas iguales seguidas; 🔦 si la cámara tiene `torch`. Está en Vender, Cargar compra, Entradas y salidas y la
  ficha del producto (ahí con `continuo: false` y `alLeer`, solo llena el código).

## Varios códigos por producto y alta rápida desde Compras
- `producto_codigos`: otros códigos de un producto (por ejemplo, el envase nuevo), además del principal (`productos.codigo`).
  Un código es de un solo producto (principal u otro, por negocio; lo controlan `agregar_codigo`, el trigger
  `productos_codigo_principal` y `codigo_usado_por`). `producto_json` trae `codigos`; `catalogo.js` los indexa
  (`codigosDe`, `mapaPorCodigo`), así Vender, Compras y Entradas y salidas los encuentran. `producto_por_codigo` los usa al
  leer facturas, y `registrar_compra_factura` guarda como otro código un código de barras nuevo de un producto que ya tenía.
- Ficha del producto: "Otros códigos" se agregan (también con 📷) y se quitan al momento (`agregar_codigo` / `quitar_codigo`;
  si el producto no tenía código, el agregado queda como principal).
- `alta-producto.js` (`productoNoEncontrado`): en Cargar compra y Entradas y salidas, un código o nombre que no está ofrece
  crear el producto ahí mismo (`guardar_producto`) o agregarle el código a uno existente; el producto se suma a la lista.

## Botón "atrás" (celular y navegador)
- `ui.js`: los enlaces a secciones (`#/...`) y `ctx.ir` usan `location.replace`, así cambiar de sección no suma historial.
  Cada ventana (`modal`) hace `pushState`; "atrás" cierra la de arriba. Sin ventanas abiertas, el `popstate` sigue con
  `history.back()` hasta salir de la app (salteando las entradas de ventanas ya cerradas). Un `popstate` con otro `#` es un
  cambio de sección, no el botón atrás.

## Entregas pendientes (vender más de lo que hay)
- Al cobrar, si un producto se vende por más de lo que hay en stock (según el catálogo del navegador), Vender pregunta:
  se lleva todo ahora (el stock estaba mal: sale todo, como antes) o se lleva lo que hay y el resto queda pendiente, a
  nombre del cliente o de un nombre y teléfono. `registrar_venta` tiene `p_entrega {nombre, telefono}` y por renglón
  `pendiente`: se cobra todo, del stock sale solo lo entregado, y lo pendiente va a `entregas_pendientes`.
- `comprometido(producto)`: lo pendiente de entregar. `pedidos()` lo suma (stock − comprometido ≤ mínimo; trae
  `para_entregar` y la nota `entregas`). Vender muestra el aviso (`entregas_pendientes()`) y "Entregar"
  (`entregar_pendiente`, cualquier usuario, con stock suficiente) lo saca del stock sin plata.
- `devolver_venta` descuenta primero de lo pendiente (`descontar_pendiente`: eso no vuelve al stock); `anular_venta` cancela
  lo pendiente y devuelve al stock solo lo entregado. `venta_json` trae `pendientes`, y el ticket los imprime.

## Que nada quede "Cargando…" para siempre
- `base.js`: cada pedido a Supabase se corta a los 30 s (las funciones, a los 2 min) y `llamar`/`funcion` además usan
  `conLimite` (por si la espera es antes del pedido). El error es "La base tardó demasiado en responder" (código `red`).
  Una venta cortada así se puede volver a cobrar: la clave de la venta evita registrarla dos veces.
- `createClient` con `auth.lock` directo (sin `navigator.locks`): con la pestaña un rato sin usar, ese bloqueo podía quedar
  tomado y la app quedaba esperando sin fin.
- `mostrarSeccion`: si la sección no se pudo cargar, muestra "No se pudo cargar" con Reintentar y Recargar la página.

## PDF de Productos (productos_pdf.js)
- "📄 PDF" en los filtros de Productos: lo que se ve (`visibles()`: grupo, categoría, búsqueda y orden), en **A4**. Listado (stock,
  mínimo, costo y precio opcionales, con la mercadería valorizada) o Planilla para contar (columna "Contado" vacía; el stock del
  sistema, opcional). Sin consultas a la base: usa lo que ya cargó la pantalla. Los PDF de reportes van en A4.
## PDF de Compras (compras_pdf.js)

📄 PDF en los filtros de Compras: las compras que se ven (Todas o Factura pendiente, y la búsqueda), en un período Desde/Hasta (por el día de la compra), en A4, de la más vieja a la más nueva. Con la tilde "Con el detalle", debajo de cada compra van sus productos (`compra`, de a 6 consultas). Las anuladas van en gris y no suman; el total es neto de lo devuelto, y al pie se separa lo pagado con la caja, a cuenta y aparte. Los reportes en PDF van en A4.

## PDF del cierre de caja, de Clientes y de Proveedores a pagar (informes_pdf.js)

- **Cierre de caja**: 📄 PDF en el resumen del turno (al cerrar y en Turnos anteriores), al lado de "Imprimir cierre" (el ticket). En A4: el resumen del turno como el ticket, el conteo de billetes al costado, las notas, todos los movimientos del turno y líneas para firmar (Cerró / Controló).
- **Clientes**: 📄 PDF en los filtros: los que se ven (Todos o Deben, la búsqueda y el orden). Con "Deben" sale "Clientes que deben", en grilla y con una columna en blanco "Cobrado / notas" para salir a cobrar. Al pie, el total que deben.
- **Proveedores a pagar**: 📄 PDF en la ventana Vencimientos (Hoy, Compras y Proveedores; recibe `ctx`): lo que vence hasta el día elegido, agrupado por proveedor (con lo que tiene a cuenta sin aplicar), lo vencido en rojo, una columna en blanco "Pagado / notas" y el total.
- Los textos que pueden ser largos van con `textoPdf` (ui.js), que pasa al renglón de abajo y devuelve cuánto se alargó.

## Reportes → Ingresos y egresos (reporte_flujo, base 70)

Solapa de Reportes con el mismo período: la plata que entró y salió, por grupo, por forma de pago y por día, más el detalle sin las ventas (esas van sumadas). **Saldo = ingresos − egresos del período** (no es lo que hay en la caja ni en el banco). 📄 PDF en A4 (`pdfFlujo`, informes_pdf.js).
- Sale de `caja` (los movimientos no se borran; una anulación es otro movimiento al revés) clasificada por columna: `ajuste` (sobrante/faltante), `manual`, `cc_id` (cobros de cuenta corriente), `cc_prov_id`/`compra_id` (pagos a proveedores, compras con la caja; los ingresos son devoluciones y anulaciones), `venta_id` (ventas; los egresos son devoluciones y anulaciones), señas por el concepto; más lo que salió **fuera de la caja**: pagos a proveedores no de caja y no anulados (`cc_prov`), y compras sin proveedor pagadas aparte menos lo devuelto.
- No entran: ventas a cuenta corriente (cuentan al cobrarse), compras a cuenta de un proveedor (al pagarse) y el retiro del cierre (no es un movimiento de caja). tests/69.

## Lista de precios (para imprimir y etiquetar)
- Productos: **precio en la tabla** (`enLinea`): tocar el valor abre un campo; Enter o salir guarda, Esc cancela. Con
  `cambiar_precio(p_id, p_precio)` (dueño; deja el producto sin margen automático; tests/33). Tocar el **stock** abre la ficha de stock (abajo).
- Productos → "📥 Importar" (`importar.js`, solo dueño): lee .xlsx (a mano: zip con fflate + DOMParser, la primera hoja;
  sin librerías de planillas) o CSV (; , o tab, UTF-8 o Windows-1252). Adivina las columnas por el título (`CAMPOS`, sin tildes), muestra
  las primeras filas y manda de a 1000 a `importar_productos(p_filas, p_actualizar)`: por código (o alternativo; sin código, por
  nombre) actualiza precio/costo/categoría (con precio, deja de tener margen automático; el stock no se toca) o crea con stock
  inicial; la categoría se crea si no existe; cada fila con error vuelve en `errores` (con su número) sin cortar las demás. tests/29.
- Productos → "Lista de precios" (`listaprecios.js`, solo dueño). `lista_precios(p)`: `{categoria_id, proveedor_id,
  compra_ids, compras_desde, precio_desde, texto}`, se combinan; trae costo, precio y, según el filtro, `precio_antes`
  (antes del primer cambio desde la fecha), `cambio` y `llego`. Se puede destildar productos.
- `cambios_precio`: historial de precio y costo de cada producto, cargado por el trigger `productos_cambio_precio` (desde
  la ficha, compras, aumentos o facturas); se completó con las compras y los aumentos de antes.
- Sale en PDF (jsPDF): lista (con o sin costo, con el precio anterior) o etiquetas 3 × 8 por hoja A4 (sin costo). En PDF
  y no con imprimir del navegador, porque en la PC del local Chrome imprime directo en la comandera.

## Precios y márgenes (como en GScom)
- `productos.margen`: con margen, el precio sigue al costo. El trigger `productos_precio_sigue_costo` recalcula
  `precio_por_margen` (costo + margen, redondeo de Ajustes) cuando cambia el costo y el precio no se cambió en el mismo
  momento (compra, factura, ficha). Sin margen, el precio es fijo. En la lista de Productos se marca "auto".
- Productos → "Precios y márgenes" (`precios.js`, reemplaza a "Aumento de precios"): solapa Actualizar precios (precio de
  venta de los fijos, o costo: los de margen recalculan) con el redondeo elegido; solapa Asignar margen (calcular y dejarlo
  automático, o quitarlo). A qué productos: búsqueda, los que se ven en la lista, todos, categoría o proveedor (habitual).
  Vista previa con la misma cuenta que la base y destildar. `ajustar_precios(p)` lo aplica y lo deja en aumentos /
  aumento_cambios (con `margen_antes`/`margen_despues`); `deshacer_aumento` vuelve también el margen.
- Ficha: Margen % y la tilde "Margen automático" (`margen_producto`). `aumento_masivo` queda pero ya no lo usa la pantalla.
- Configuración de precios (antes en Ajustes → Precios): pestaña "Configuración" de Precios y márgenes. `redondeo`
  (`guardar_redondeo`) y `margen` (`guardar_margen`): el margen automático de los productos nuevos (0 = precio fijo).
  `registrar_compra_factura` se lo pone a los nuevos de una factura (después de la compra, para no pisar el precio
  elegido); la pantalla, al alta rápida (`alta-producto.js`) y a "Nuevo producto" (con `margen_producto`; sin costo
  quedan con precio fijo).
- Cargar compra y Cargar desde factura muestran, en los productos con margen automático, el precio en que van a quedar.

## Impuestos en la factura (IVA por renglón, percepciones, impuestos internos)
- La IA lee la alícuota de IVA de cada renglón (aunque la factura mezcle 10,5% y 21%) e `impuestos_internos` aparte
  (número, 0 si no hay: el esquema ya usa los 16 campos que pueden ser null).
- En la revisión, cada renglón tiene su IVA editable (`alicuota` en la línea) y un control compara el IVA de los renglones
  con el de la factura. El costo = neto × (1 + IVA si se tilda + percepciones si se tilda + impuestos internos); percepciones
  e internos se reparten en proporción al neto. Las tildes "Sumar el IVA / las percepciones al costo" se recuerdan en la PC
  (para un monotributista son costo; un responsable inscripto los descuenta).
- Cargar compra (a mano) tiene lo mismo: "Los costos que cargás" ya incluyen el IVA o son sin IVA (alícuota por renglón y
  tilde "Sumar el IVA al costo"), percepciones (con su tilde) e impuestos internos como importes de la factura, repartidos
  según el importe de cada renglón. Se guarda el costo final de cada producto, el total propuesto suma todo y las notas
  dicen cómo se calculó. Las tildes se comparten con Cargar desde factura.

## Alta rápida desde caja (productos "a revisar") y Varios desactivable
- En Vender, un código o nombre que no está ofrece crearlo ahí (`alta_desde_caja`, también el empleado): nombre opcional
  (vacío = "Producto <código>"), código y precio. Queda `productos.a_revisar` con costo 0 y precio fijo, y se agrega a la venta.
  Hasta 500 sin revisar por negocio. Varios con la tilde "Es un producto que no está cargado" lleva al mismo alta.
- Un **código leído** que no está (con internet): arriba del alta, "¿Ya lo tenés cargado con otro código?" busca en el catálogo
  (flechas y Enter) y, confirmando, `agregar_codigo_caja` (base 68: también el empleado, sin costo en la respuesta; mismas reglas
  que `agregar_codigo`, que sigue siendo del dueño) se lo agrega al producto elegido, que entra a la venta.
- Mientras está a revisar, su stock no cuenta: Pedidos no lo propone y Vender no pregunta por faltantes (queda en negativo).
- Productos tiene el filtro "A revisar" (con aviso) y la etiqueta en la lista y en la ficha; al guardarlo desde la ficha
  (`guardar_producto`) con costo > 0 deja de estar a revisar (base 63; sin costo, sigue a revisar). Mientras está a revisar,
  la ficha deja cargar el stock real ahí mismo (va como ajuste "Stock inicial"); después, solo con Ajustar stock. Inicio le avisa al dueño cuántos hay, con botón a ese filtro.
- Varios: ya no hay botón ni opción en Ajustes (#182): va con la tilde "No crear el producto" de "No está cargado". La config
  `varios` se borró en base 63; si alguien la pusiera en false, el trigger de `venta_items` rechazaría la venta sin
  producto). Reportes muestra lo vendido como Varios (`reporte().varios`).

## Entregas pendientes visibles fuera de Vender
- `entregas.js`: `aQuien(e)`, `porProducto()` y `avisarListas(ids)` (sobre `entregas_pendientes()`).
- Inicio lista las entregas pendientes (todos los usuarios), con estado "lista para entregar" / "esperando mercadería".
- Pedidos muestra en el renglón "📦 Para entregar: 6 a Juan Perez (venta #23)"; Productos, "📦 N a entregar" en el stock
  (detalle al pasar el mouse) y un aviso en la ficha.
- Al guardar una compra (a mano o desde la factura), si llegó mercadería para entregas pendientes, avisa a quién entregar.

## Encargos (sin pagar o con seña)
- Tabla `encargos` (numero por negocio): producto, cantidad, cliente o nombre/teléfono, notas, seña y su forma. No es una
  venta y no toca el stock; cuenta en `comprometido()` y Pedidos lo muestra en la nota "(encargo #N)".
- `registrar_encargo(p)` (cualquier usuario): la seña entra a la caja del turno ("Seña encargo #N"). `encargos()` lista los
  pendientes (`lista` = hay stock). `cancelar_encargo(id, p_devolver, motivo)`: con seña hay que elegir devolverla (egreso
  de la caja con su forma) o que quede para el negocio.
- Vender: botón "📋 Encargo" (alta, `encargos.js`), aviso "📋 N encargos" → "Pasar a la venta". `registrar_venta` recibe
  `p_encargos` y acepta la forma de pago "Seña" hasta la suma de las señas (no entra a la caja otra vez); los encargos
  quedan entregados. Anular esa venta los vuelve a pendiente (trigger) y la parte "Seña" no sale de la caja.
- Inicio, Productos y el aviso al cargar una compra muestran también los encargos.
- Encargos en partes (`20261210120000_encargos_parciales`): `encargos.entregado` y `sena_usada`, y `encargo_entregas` (cada
  entrega con su venta). `p_encargos` acepta `{ id, cantidad }`; no se entrega más de lo que hay en stock ni de lo que falta.
  La seña se descuenta hasta el importe de lo entregado y el resto queda para la próxima entrega. `encargo_json`: `cantidad`
  y `sena` son lo que falta entregar y la seña que queda (`encargado`, `entregado`, `sena_dejada` aparte). Vender pasa solo
  lo que llegó ("Pasar 10 a la venta") y sin stock no deja pasarlo. Anular la venta devuelve al encargo lo de esa venta.

## Promociones por cantidad (Productos → 🎁 Promociones)
- Tabla `promociones` (solo por funciones). `tipo`:
  - `lleva_paga`: lleva N, paga M.
  - `precio`: N por $X.
  - `unidad_pct`: la N-ésima con % menos.
  - `desde_pct`: llevando N o más, % menos; con N = 1 es una oferta simple.
- Otras columnas:
  - `productos` (bigint[]): las unidades se juntan; no entran productos por kilo.
  - `desde` / `hasta`: fecha del negocio.
  - `dias`: 1 = lunes … 7; vacío = todos.
  - `formas`: vacío = todas; si no, todos los pagos de la venta (sin la seña) tienen que ser de esas.
  - `activa`.
  - El % es entero, para redondear igual en la base y en el navegador.
- Funciones:
  - Dueño: `promociones()` (con `hoy`), `guardar_promocion(p)` y `borrar_promocion(id)`. Al borrar, las ventas guardan el nombre.
  - Todos: `promociones_vigentes()`, las de hoy; Vender las pide al entrar.
- **La cuenta está dos veces y tiene que dar igual:** `promo_descuentos` / `promos_venta` en la base (la que vale) y `calcularPromos` de `promos.js`.
  - Entran los renglones de productos por unidad a precio de lista. Un precio cambiado a mano o un producto por kilo no entran.
  - Las unidades van de la más cara a la más barata; a igual precio, en el orden de los renglones. Los grupos de N se arman desde la más cara.
  - Todo se calcula en centavos.
  - En "N por $X", lo descontado se reparte en proporción al precio; la última unidad del grupo se lleva el redondeo.
  - Con varias promociones, primero va la que más descuenta, y sus renglones ya no entran en otra.
- **En la venta:**
  - El descuento queda en cada renglón (`venta_items.promo`, `promocion_id`, `promo_nombre`; el `importe` ya rebajado) y en
    `ventas.descuento_promos`. El `subtotal` es después de promociones. Así devoluciones, reportes por producto y ganancia lo toman solos.
  - No cuenta para el tope de descuento del empleado.
  - `registrar_venta(..., p_sin_promos, p_promos)` recibe las que quitó el cajero y lo que calculó Vender. Si la base calcula otra cosa,
    corta con hint `promos` y Vender vuelve a pedir las vigentes.
- **Vender:**
  - Como dependen de la forma de pago, `totales()` calcula con las formas elegidas; con dos medios, si uno queda en 0, recalcula sin ese.
  - En el renglón aparece 🎁 con lo descontado y una × para quitarla.
  - Arriba de la venta, `#sugerencias` muestra las que se completan con hasta 3 unidades más, las que valen con otra forma de pago y las
    quitadas ("Volver a aplicarla").
  - El ticket muestra cada promo debajo de su renglón y "Ahorraste $X en promociones".
- **Combos** (`tipo = 'combo'`, migración 20261223120000_combos.sql):
  - `componentes`: [{ productos: [id], cantidad }], de 2 a 10. Cada parte es un producto o varios que valen igual; un producto va en una sola parte.
  - `precio` fijo o `pct` (uno de los dos). `productos` tiene todos los productos de las partes y `cantidad` las unidades del combo.
  - La cuenta está en `promo_combo` (base) y `descuentosCombo` (promos.js). De cada parte, sus unidades de la más cara a la más barata.
    Se arman tantos combos como alcance la parte que menos tiene. Dentro de cada combo, las unidades van en el orden de las partes.
    Con precio fijo se reparte en proporción y la última unidad se lleva el redondeo; con %, se redondea por unidad.
  - Sugerencia en Vender: si ya hay algo del próximo combo y faltan hasta 3 unidades ("Con 1 Coca más: …").
- **Reportes:** `reporte_promos(desde, hasta)` (aparte de `reporte()`, que no se tocó) da lo descontado, en cuántas ventas y por promoción
  (agrupado por `promo_nombre`: sigue aunque se borre). Tarjeta "Promociones" en Descuentos y recargos y la tabla "Promociones".

## Catálogo general de productos (compartido)
- `catalogo_general`: unos 78.500 productos con código de barras de **Precios Claros (SEPA)**, datos abiertos de la Secretaría de Comercio
  (17 cadenas), unificados por código con `tools/catalogo-general` (ver su LEEME). Los datos van en migraciones generadas: la
  primera `…_catalogo_general_datos.sql`; las que lo actualizan (`sql.js --reemplazar`) borran y vuelven a cargar (`…_catalogo_general_mas_cadenas.sql`, `…_catalogo_general_sepa_25_11.sql`).
  Los CSV originales (unos 4 GB) no se suben: quedan en `Bases productos/`, excluida en `.git/info/exclude`.
- Columnas: `codigo`, `nombre`, `marca`, `contenido` + `unidad`, `precio_ref` (mediana de las cadenas, noviembre 2026, solo como guía),
  `cadenas` (para ordenar), `categoria` (sugerida, deducida del nombre por palabras en `tools/catalogo-general/categorias.js`: la que
  aparece primero en el nombre gana; clasifica la mitad, casi todo lo de kiosco y almacén) y `busca` (generada: sin mayúsculas ni acentos).
  Solo de lectura, por funciones:
  - `catalogo_general_buscar(texto, límite)`: por código (con `codigo_variantes`: el UPC con o sin el 0 de adelante) o por palabras
    (todas tienen que estar). Marca `ya` si el negocio tiene ese código (principal u otro).
  - `agregar_desde_catalogo(items)` (dueño, hasta 500): crea los productos con nombre, marca y contenido; saltea los que ya tiene.
    `stock` (entero, opcional): queda como "Stock inicial" en movimientos_stock, como desde la ficha. Sin costo o sin categoría, el
    producto queda `a_revisar` (Productos → A revisar), como lo creado en la caja.
    Con `categoria: 'sugerida'` usa la categoría del negocio que se llama igual, y si no la tiene la crea (`categoria_por_nombre`).
  - `crear_categorias(nombres)`: Productos → Categorías → "Crear las categorías sugeridas" (`CATEGORIAS` de catalogo_general.js,
    la misma lista que categorias.js: si se cambia una, cambiar la otra).
- **Productos:** `marca`, y `contenido` + `unidad` (g, kg, ml, l, un, m), opcionales. `leer_contenido` acepta "lts", "cc", "gr"…
  `guardar_producto` cambia marca y contenido solo si vienen en el pedido. El buscador del navegador también busca por marca.
- **Pantallas** (`catalogo_general.js`):
  - Productos → **📦 Cargar productos** (`pantallaCatalogoGeneral`), pensada para recorrer la góndola: un código escaneado (o escrito +
    Enter) va directo a la lista: del catálogo general si está; si no, como **nuevo** (`{ nuevo: true, nombre, codigo, categoria_id }`,
    el nombre se escribe en la fila); si el negocio ya lo tiene, avisa. Buscando por nombre: tildar resultados, o "＋ No está: cargar
    … como producto nuevo". Lo último agregado va arriba con el foco (nombre o precio); Enter pasa al campo siguiente y en el stock
    vuelve al buscador. Costo y precio (margen % opcional, con el redondeo de Ajustes; "Usar los precios de referencia"), categoría
    (de fábrica, "la sugerida de cada uno"; los nuevos llevan la suya en la fila), Agregar: todo en un solo `agregar_desde_catalogo`
    (los nuevos: código que ya tiene el negocio → error; sin costo o categoría → a revisar).
  - Al completar desde el catálogo general (ficha, Compras), si el negocio ya tiene una categoría con el nombre de la sugerida, la elige.
  - `delCatalogoGeneral(codigo)` completa nombre, marca y contenido al crear con código: ficha de Producto nuevo, Vender
    ("No está cargado": el nombre ya viene y el foco va al precio) y Compras / Entradas y salidas (`alta-producto.js`).
  - **Vender, buscando por nombre** (desde 3 letras, con una pausa de 400 ms): debajo de los productos del negocio, "📚 Del catálogo
    general" con los que no tiene (hasta 8; `sugeridos` lleva `{ _general }`, se eligen con flechas, Enter o clic). Elegir uno abre el
    alta rápida con su código (`delGeneral` → `altaRapida(codigo, n, { delCatalogo: true })`), que completa el resto.
- **Marca y contenido en otras pantallas:**
  - Precios y márgenes → "¿A qué productos?" → **Una marca**: agrupa sin mayúsculas ni acentos ("COCA COLA" = "Coca Cola"), del lado del navegador.
    La búsqueda de Productos y la de Precios también miran la marca.
  - **Precio por unidad de medida** (`precioPorUnidad`, obligatorio en góndola): con el contenido, el precio por kg, litro o metro, o "c/u"
    si el envase trae varias unidades. Va en las etiquetas (abajo a la derecha, debajo del precio) y en la lista de precios en PDF (columna
    "Por kg / l", solo si alguno tiene contenido). Los productos por kilo no lo llevan: su precio ya es por kg.
- El módulo se llama `catalogo_general.js`, con guion bajo: `pages.yml` solo marca la versión de los nombres `[a-z_]+.js`.

## Ficha de stock (Productos → tocar el stock)
- `movimientos_stock` lleva `tipo` (`inicial`, `ajuste`, `venta`, `venta_anulada`, `devolucion`, `entrega`, `compra`, `compra_anulada`,
  `devolucion_compra`, `entrada`, `salida`, `entrada_anulada`, `salida_anulada`, `recuento`, `recuento_anulado`) y el comprobante (`venta_id`, `compra_id`, `devolucion_id`,
  `devolucion_compra_id`, `remito_id`, `recuento_id`, con referencias compuestas). **Toda función que mueve stock anota su movimiento con el tipo y el
  comprobante** (una nueva también). `registrar_venta` lo anota desde `20270215120000_ficha_de_stock` (con la fecha de la venta; las
  de antes se agregaron ahí). "Stock inicial" toma el tipo `inicial` solo (trigger `movimientos_stock_tipo`); el resto sin tipo queda `ajuste`.
  Solo comprobantes internos: la factura electrónica no entra.
- `ficha_stock(producto, desde, hasta)` (todos los usuarios, sin costos; días del negocio): `inicial`, `entradas`, `salidas`, `final`,
  `cantidad` y `movimientos` (hasta 3000, en orden) con `stock` después de cada uno, `numero` (#23, DV-0001, el comprobante del proveedor,
  DP-0001, RI/RE-0001), `tercero` (cliente o proveedor), `detalle` (motivo del ajuste, de la entrada o salida, de la devolución) y `usuario`.
  **El final es el stock de ahora menos lo movido después del período**: la ficha siempre cierra con el stock real. tests/61.
- `ajustar_stock` exige el motivo (si cambia el stock) y deja un comprobante AJ (ver Recuento de stock). Pantalla `ficha_stock.js` (`pantallaFichaStock`, una `subpantalla` de Productos):
  rangos (hoy, 7 días, este mes, mes pasado, 90 días, este año, fechas; los chips son `htmlPeriodo` / `activarPeriodo` de `periodo.js`), tarjetas, tabla y "Ajustar stock" (dueño: stock contado + motivo de
  una lista, `MOTIVOS`). Un renglón abre `verVenta`, `verCompra` o `verRemito` (exportado de remitos.js). También desde la ficha del
  producto: "📋 Ver movimientos o ajustar", al lado del stock.
- **El stock de un producto ya cargado solo cambia por un movimiento con comprobante o con "Ajustar stock"** (`20270216120000_stock_solo_con_ajuste`):
  `guardar_producto` lo acepta al crear ("Stock inicial"); al editar, otro stock corta con un error (el mismo, o sin él, se guarda). La
  ficha del producto lo muestra sin poder editarlo y no lo manda. Ya no se anota "Corrección desde la ficha" (queda en los movimientos viejos).

## Recuento de stock (Productos → 📋 Recuento de stock, solo el dueño)
- `recuentos` (AJ-0001 por negocio, `etiqueta_recuento`; estado `abierto` | `confirmado` | `anulado`; **uno abierto por negocio**) y
  `recuento_items` (uno por producto). El recuento abierto vive en la base: cada producto se guarda al contarlo (`contar_recuento(producto,
  contado)`, lo empieza si no hay; `null` lo saca), así se sigue otro día o desde otra PC. `recuento_abierto()`, `empezar_recuento({motivo,
  notas})`, `descartar_recuento()`.
- **Lo vendido mientras se cuenta:** la primera vez que se cuenta un producto se guarda `stock_al_contar`; corregir lo contado no lo cambia
  (para contarlo de nuevo desde cero, se saca y se vuelve a contar). `confirmar_recuento({id, motivo, notas})` aplica la diferencia
  (contado − stock al contar) sobre el stock de ese momento y guarda `stock_antes`, `diferencia`, `costo` (el del producto al confirmar:
  el comprobante no cambia después) y `stock_despues`. Los contados sin diferencia quedan en el comprobante, sin movimiento.
- Movimientos `recuento` / `recuento_anulado` con `recuento_id` (la ficha de stock muestra AJ-0001 y el motivo; el dueño lo abre).
  `anular_recuento(id)`: el movimiento al revés. `recuentos()` (los últimos 300 con faltante, sobrante y neto al costo) y `recuento(id)`.
- Pantalla `recuento.js` (`pantallaRecuento`, `verRecuento`, PDF con jsPDF): escáner con "Cada lectura del lector suma 1" (cada PC lo
  recuerda, localStorage `recuento-suma`; lo pesado siempre se escribe), guardado con una pequeña espera por producto, ⚠️ en las diferencias
  grandes, y un código escaneado con el foco en una cantidad se toma como el próximo producto. tests/64.
- **Ajustar stock de un producto también deja un AJ** (base 66, `recuentos.origen` = `recuento` | `ajuste`): `ajustar_stock` crea un AJ de un
  renglón ya confirmado (misma numeración; no toca el recuento abierto) y devuelve `comprobante {id, numero, etiqueta}`. El movimiento sigue
  siendo tipo `ajuste` (con su motivo) y lleva `recuento_id`. "Stock inicial" (primera carga de un producto a revisar) no deja comprobante.
  La lista "Ajustes anteriores (AJ)" (`recuentos()`, con `origen` y `producto`) muestra los dos. tests/65.
- **Ficha del producto:** "📋 Movimientos" (la ficha de stock) y "✏️ Ajustar stock" (`ajustarStock` de ficha_stock.js, la misma ventana
  de la ficha de stock) por separado; ajustar desde ahí no cierra la ficha.

## Ayuda
- `ayuda.js`: preguntas frecuentes y cómo hacer cada cosa (array `TEMAS`, por sección; `a: true` = solo el dueño), con
  buscador sin acentos. Sin IA ni base. Se abre con "? Ayuda" del bloque del usuario, abajo del menú (sección `#/ayuda`,
  `aparte`: no está en los bloques de secciones). **Al agregar o cambiar una función, actualizar su tema acá.**

## Vender: pantalla, cobro y teclas
- **Destello, bip y ✓:** el renglón agregado (o sumado) destella (`nuevo` en `pintar`), `bip()` suena al agregar (botón 🔊/🔇,
  localStorage `vender-sonido` por PC; `sonidoError` suena siempre) y al cobrar `ventaLista` muestra un ✓ con el número, el total y
  el vuelto (se va solo, con un clic o con la próxima tecla).
- Estilos en `vender.css` (clases `v-`). `--v-oscuro` (verde oscuro) es el fondo de "Total a cobrar" y del encabezado de la
  lista de la venta; el botón elegido ($ / %, forma de pago) usa `--primario`. Arriba, las entregas pendientes y los encargos
  en una fila fina; la columna de la venta termina a la altura del panel de cobro.
- **Renglones:** el último agregado se **muestra** arriba (y resaltado), pero `venta.items` sigue en el orden en que se
  cargaron: la venta y el ticket salen en ese orden, y las entregas pendientes (`preguntarFaltantes`) usan la posición de
  cada renglón. "Stock en sistema: N" avisa cuando se lleva más de lo que hay.
- **Cobrar** (F2 o el botón): primero `preguntarFaltantes` y después `confirmarCobro`, **antes de grabar**: Imprimir (P) y
  No imprimir (N) graban; Seguir cargando (Esc) vuelve sin grabar. Enter es Imprimir si `config.ticket` es `siempre` y No
  imprimir en los demás casos (la ventana sale siempre).
- **Teclas** (`ctx.alTeclear`): F1 Efectivo, F2 cobrar, F3 Fiado (sin cliente, primero lo pide; en Vender no abre el buscar
  del navegador), Alt + 1…9 los accesos rápidos, Esc limpia el buscador. Con una ventana abierta, F3 y Alt + número no actúan.
- Un código que no existe (lector, teclado, cámara o etiqueta de balanza) suena (`sonidoError`, dos tonos con Web Audio, sin
  archivos) y queda seleccionado para que el próximo escaneo lo reemplace.
- El descuento arranca en % (`descPct: true` en `vacia()`). Los botones de billetes de "Paga con" están ocultos con CSS
  (`.v-paga .billetes`); el código sigue.

## Ventas sin conexión (app/js/sinconexion.js)
- Si `registrar_venta` falla por la conexión (código 'red': sin internet o la base tardó), Vender guarda la venta en la PC
  (localStorage `kioscos.sin-conexion.<negocio>`) y desde ahí guarda sin esperar; cada 20 s prueba `estado_app` y, cuando
  vuelve, sube las guardadas de a una. Vender abre sin internet con la caja y las promociones de la última vez
  (`kioscos.caja.<negocio>`, guardadas al abrir Vender con internet). Barra `#sin-conexion` (index.html) abajo al centro.
- La venta guardada lleva `p_sin_conexion { fecha, usuario_id, promos: [{ k, promocion_id, descuento }] }` y en cada renglón
  `precio` y `lista` (lo de la PC en ese momento): la base la registra con esa fecha (no más de 7 días atrás), a nombre de
  quien la hizo, con esas promociones y ese precio de lista (sin controlar `p_promos`), y la marca `ventas.sin_conexion`.
  El producto dado de baja después se acepta; el tope de descuento del empleado se controla igual (al subir pide el PIN
  del dueño con "Subir ahora"). Sin encargos. La clave de siempre evita duplicarla.
- **Cuenta corriente sin internet** (base: `20270303120000_cuenta_corriente_sin_conexion`, tests/76): la lista de clientes (deuda, límite,
  descuento) queda en la PC (`kioscos.clientes.<negocio>`: `sc.recordarClientes` / `clientesGuardados` / `actualizarClientes`, al entrar con
  internet, al elegir cliente y después de subir). Sin internet "Elegir cliente" usa esa lista (dice de cuándo es la deuda; sin "Nuevo cliente").
  El límite se mira con la deuda guardada + lo fiado sin subir (`sc.fiadoSinSubir`): si lo pasa, avisa y deja seguir. La base acepta `Fiado` con
  `p_sin_conexion` (la `Seña`, no), anota el cargo en `cc` con la fecha de la venta y no la frena por el límite (la mercadería ya se llevó).
- **Entregas para después sin internet** (misma migración y tests/76): `preguntarFaltantes` resta del stock del catálogo lo llevado en las ventas
  sin subir (`sc.llevadoSinSubir`) y avisa que el stock es el de la última conexión; la venta guardada lleva `p_entrega` y `pendiente` por
  renglón, y la base los acepta con `p_sin_conexion` (la entrega queda con la fecha de la venta). Los encargos siguen necesitando internet.
- Producto no cargado sin internet (alta rápida de Vender): va como renglón { nombre, importe, nuevo: { nombre, codigo, precio, cantidad } };
  `sc.resolverNuevos` lo crea con alta_desde_caja antes de registrar_venta (al subir, o al cobrar si ya volvió internet) y
  guarda lo creado en la cola; si el código ya existe usa ese producto.
- Cerrar turno (caja.js): `sc.antesDeCerrar` ofrece subir las que quedan (o cerrar igual: entran en el próximo turno).
- **La app abre sin internet** (para vender en un lugar sin señal, con el celular):
  - sw.js guarda copia de los archivos cada vez que se abre con internet: la página primero de internet (a los 4 s, la copia);
    JS/CSS con `?v=<commit>` y cdn.jsdelivr.net, la copia si la hay (cada versión es un juego fijo); al bajar index.html de otra
    versión borra los archivos de las viejas. Supabase y version.json no pasan por el service worker. Copia por alcance (app y /prueba/).
  - Al entrar con internet se guarda datos_inicio (`kioscos.inicio`, `sc.recordarInicio`) y la caja (`sc.prepararCaja`, sin abrir Vender).
  - `iniciar()` (app.js): sin red (navigator.onLine, o getSession/datos_inicio fallan por la red en 10 s) y con usuario con PIN
    guardado (`hayUsuario`), `arrancarSinConexion`: datos guardados, `cat.cargarGuardado`, `sc.marcarSinConexion` y directo a
    Vender. Las demás secciones muestran "necesita internet" con "Ir a Vender". Salir de la cuenta borra `kioscos.inicio`.
  - Las ventas se suben con la app abierta (no hay subida en segundo plano). Pasadas las 16 h del PIN, pide usuario y PIN y sube.
  - Pruebas: tests/44 (la base). Lo del aparato, a mano: abrir con internet, cortar la red, recargar.

## Estilo común de las pantallas
- Hoy, Caja, Productos, Compras, Reportes, Clientes, Proveedores y Entradas y salidas usan las clases `c-` de `app.css`
  (Productos además las `p-` de `productos.css`). **Una pantalla nueva usa las mismas:**
  - `c-tarjetas` / `c-tarjeta` + color (`verde`, `azul`, `violeta`, `rojo`, `naranja`, `gris`) con `c-ico` (un SVG de trazo),
    `.etq`, `.valor` (el monto en un renglón) y `c-sub`. `de-a-tres` (filas de tres) y `r-tarjetas` (Reportes: cada grupo
    ocupa todo el ancho). Gris cuando no hay nada que mostrar.
  - `c-filtros` con `c-buscar` (buscador con lupa) y `.chips` (el elegido en verde) con su cantidad (`c-cuenta`).
  - `c-tabla` (encabezado verde grisáceo, un tono más oscuro) y `c-titulo` (título de sección con ícono).
  - `c-nombre` / `c-inicial` (círculo con la inicial) y `c-saldo` (`debe`, `favor`) en las listas de clientes y proveedores.
- Los íconos son SVG de trazo escritos en cada pantalla (`const ICO = { … }`), que toman el color del texto.
- Detalles compartidos: `verVenta(id, ctx, alCambiar)` de caja.js (ver, devolver, anular) se abre también desde la cuenta del
  cliente; `verCompra(id, ctx)` de compras.js, desde la del proveedor (con un `ctx` cuyo `recargar` vuelve a armar la ficha).
- **Campo de escanear** de Cargar compra y Entradas y salidas: `campoEscaner(texto)` + `seguirLector(input)` de `escaner.js`
  arman el mismo campo que Vender (clases `v-busca`, lupa y "Clic acá para escanear" / "Lector listo"), dentro de
  `.buscador.escanear` (recuadro blanco aparte); el 📷 va adentro (`botonCamara(..., { envolver: false })`). Un buscador
  común con ese tono: `.input.como-vender` (el de elegir producto en Cargar desde factura).
- En Cargar compra y Entradas y salidas, como en Vender, el último producto cargado se **muestra** arriba (`.reverse()` al
  pintar, `data-k` con la posición real) y `d.items` sigue en el orden de carga.

## F5 no recarga con algo cargado
- La venta, la compra a mano, la factura y la entrada o salida viven solo en memoria. Cada pantalla anota cuándo tiene algo
  sin guardar con `cargaSinGuardar(fn)` (`ui.js`); `hayCargaSinGuardar()` las consulta. **Una pantalla nueva de carga se suma.**
- `app.js` (`sinRecargar`): F5, Ctrl + F5 y Ctrl + R no recargan en Vender, Compras y Entradas y salidas
  (`PANTALLAS_DE_CARGA`), ni en ningún lado con algo sin guardar, y avisa por qué. Con algo sin guardar, `beforeunload` hace
  que el navegador pregunte "¿Salir del sitio?" (botón recargar, cerrar la pestaña, "Actualizar").

## Facturas al vender (control de facturas, base 80; como en GScom)
- Opcional, del dueño (Ajustes → Facturas al vender; config `control_facturas` = {activo, desde}, con `activar_control_facturas`), **apagado de fábrica
  y sin depender del módulo factura_electronica**. Apagado, todo queda como antes.
- En Vender (`control_facturas.js`): No se factura (**siempre viene marcado, sin ajuste**), Pendiente de emitir, Emitida (por fuera, con número opcional) y,
  con ARCA activa, Emitir en ARCA (reemplaza al Ticket / Factura de la ventana de cobro; lo que `fe_config.modo` marca de entrada no cuenta). Lo elige cualquier usuario.
- **Nunca frena el cobro y `registrar_venta` no se tocó:** un trigger deja toda venta como "no se factura" y lo elegido se manda después con
  `facturacion_ventas` (cola en localStorage `kioscos.cf-cola.<negocio>` por clave de venta: sirve sin conexión). `fe_pedir` va siempre después de esa marca.
- Se guarda en `fe_descartes`: sin fila = pendiente; con fila = no se factura, o `emitida` (con `numero`). Es lo mismo que "no facturable" de ARCA, así que
  lo que no está pendiente no aparece en Pendientes de facturar ni se puede emitir. Si hay factura de ARCA, manda esa.
- Sección **Facturas** (`facturas_venta.js`, `control_facturas`): pendientes (todas, sin mirar fechas), emitidas y no se facturan; se marcan varias juntas. También en el
  detalle de la venta y el aviso de Hoy. Los importes totales, solo el dueño. Pruebas: `tests/81_control_facturas.sql` y `tests/99_fe_zz_control.sql`.

## Módulos por negocio (negocios.modulos)
- La misma app se entrega según el tipo de negocio. **Lo de siempre** (mostrador: vender, caja, stock, clientes, compras…) lo tienen
  todos; los **módulos** suman secciones y funciones solo a quien los tiene: `reparto` (recorridos, pedidos fijos, rendición de
  repartidores: sodería, agua, gas, bebidas) y `envases` (retornables: comodato, depósito o venta). Un módulo nuevo se agrega al
  `check` de `negocios.modulos` (migración nueva), a `MODULOS` de ajustes.js y a esta lista.
- **Rubro** (`negocios.rubro`, el tipo de negocio como plantilla): `almacen` (kiosco, almacén: módulos `balanza`, `catalogo_general`,
  `encargos`), `reparto` (sodería, agua, gas, bebidas: `envases`, `reparto`) o `mayorista` (distribuidora: `reparto`; base 71, ver
  "Mayorista"). Al dar de alta un negocio queda `almacen`; para cambiarlo:
  `select public.admin_rubro('<id>', 'reparto');` (pone sus módulos y lo que necesita de entrada: el reparto suma la forma de pago
  "Transferencia"). Después se pueden ajustar con `admin_modulos`. Un rubro nuevo: en el `check` de `rubro`, en `modulos_de_rubro` y en
  `RUBROS` de ajustes.js. `balanza` (Ajustes → Balanza y el código PLU en el producto), `catalogo_general` (sugerencias en Vender y
  "Cargar productos") y `encargos` (botón Encargo en Vender) solo se esconden en la pantalla (la base no los bloquea: no hay nada que
  proteger); completar por código de barras desde el catálogo general sigue para todos. tests/51.
- **Panel de CarMa-Soft** (`app/admin.html` + `js/admin.js`, en `<dirección de la app>/admin.html`): lista de negocios (rubro,
  módulos, cuentas, usuarios, ventas de 30 días, última venta), **cambiar rubro**, **prender/apagar módulos**, **suspender/habilitar**
  (`negocios.activo`) y **alta de un negocio** (las cuentas del dueño y de la PC se crean antes en Authentication → Users).
  Solo entran las cuentas de `plataforma_admins`, que se cargan **a mano en el editor SQL** (nunca desde la app):
  `insert into public.plataforma_admins (cuenta) select id from auth.users where email = '…';`. Cada función `plataforma_*`
  empieza con `requiere_plataforma()`. El panel usa su propia sesión (`storageKey` aparte): no toca la cuenta del negocio iniciada
  en esa PC. Los cambios se ven en el negocio al abrir o recargar la app. tests/54.
- **Los activa solo CarMa-Soft** desde el editor SQL: `select public.admin_modulos('<id del negocio>', '{reparto,envases}');` (deja
  exactamente esos; `'{}'` los saca todos). El dueño los ve en Ajustes → Módulos, sin poder cambiarlos.
- `datos_inicio()` trae `negocio.modulos`. Una sección del menú con `modulo: 'reparto'` (SECCIONES de app.js) solo se ve y se abre si el
  negocio lo tiene (`seVe`). Cada función de la base de un módulo empieza con `perform public.requiere_modulo('reparto');` (corta con
  42501 si no lo tiene); `tiene_modulo(p)` sirve para reglas y para la app. tests/45.
- Plan del reparto, por etapas (un PR cada una): **envases** (tipos de envase, saldo por cliente, comodato/depósito/venta en Vender),
  **clientes de reparto** (dirección, zona, días de visita, orden en el recorrido), **pedidos fijos** (abonos que generan los pedidos
  del día), **hoja de ruta en el celular del repartidor** (entregado / no estaba, cobrar, envases, sin señal) y **rendición** (lo que
  cobró y los envases que trajo, contra lo que salió).

## Envases retornables (módulo envases: app/js/envases.js)
- **Tipos** (`envase_tipos`, el dueño en la sección **Envases**): nombre, qué se propone si el cliente se queda con envases de más
  (`modo`: comodato, deposito o venta) y los precios de depósito y de venta. Dar de baja no borra: los que tienen los clientes siguen.
- **Movimientos** (`envase_movs`): en cada entrega, `entregados` (llenos que dejó) y `retirados` (vacíos que trajo), y en qué quedó la
  diferencia: `comodato`, `deposito` (cuánto cambia lo que tiene el cliente), `vendidos`, `importe` (+ cobrado, − devuelto) y `vacios`
  (los del negocio: suben con lo retirado). Siempre `entregados − retirados = comodato + deposito + vendidos`. Sin cliente: ajuste de
  vacíos del negocio (`ajuste_envases`, solo dueño: mandados a llenar, compra, rotos, conteo).
- `mover_envases(p)`: canje si son iguales; si deja de más, la forma que se pasa, o la del cliente (`clientes.modo_envase`,
  `modo_envase_cliente`), o la del envase; si devuelve, baja primero el comodato y después el depósito (se devuelve lo pagado, en
  promedio) y corta si devuelve más de los que tiene. La plata va a `caja` del turno (`requiere_turno`) con la forma elegida (no Fiado).
- En la **ficha del cliente** (clientes.js → `envasesDelCliente`): saldo por envase, "Entregar / retirar envases" (los vacíos se
  completan solos con los llenos: canje) y su forma habitual. `envases()` arma la sección: totales por tipo y quién tiene envases. tests/46.
- **Al vender:** el producto lleva su envase (`productos.envase_tipo_id`, en el formulario del producto; `envase_producto`,
  `productos_con_envase`). Al cobrar, si la venta tiene productos con envase, Vender pregunta (envases.js `elegirEnvasesVenta`) los
  llenos que deja (los de los productos) y los vacíos que retira (de entrada, los mismos: canje). El depósito o la venta del envase se
  suman a la venta como renglones Varios con `envase: true` (se cobran con la venta, también fiado); `registrar_venta(p_envases)` anota
  los movimientos con `envases_mover` (la misma cuenta que `mover_envases`), atados a la venta, y corta si lo cobrado por envases no
  coincide con lo que corresponde. Todo en la misma transacción y con la clave de la venta (no se anota dos veces; sin conexión también).
  Sin cliente: solo canje o venta del envase. La devolución de un depósito en una venta sale de la caja en efectivo. tests/47.
  **Si se anula o devuelve la venta, los envases no se corrigen solos:** se corrigen desde la ficha del cliente.
- El reparto sigue en "Reparto" (abajo).

## Mayorista (rubro `mayorista`; plan en 4 etapas, un PR cada una)
- Plan: **1** descuento por cliente y bultos (hecha, base 71) · **2** levantar el pedido (hecha, base 72) · **3** salida de pedidos (hecha, base 73) · **4** venta en caliente (hecha, base 75: salida con carga: el stock pasa del depósito al vehículo
  al salir; vender a cualquiera en la calle; al rendir, lo que vuelve regresa al depósito y se ven los faltantes).
- **Descuento fijo del cliente** (`clientes.descuento`, 0–99,99 %, null = no tiene; en la ficha, solo el dueño lo cambia:
  `guardar_cliente` lo toca solo si viene `descuento`, 0 lo saca). Vender lo pone solo como descuento general en % al elegir el
  cliente (`ponerCliente`; al cambiar o sacar el cliente, se va) y dice "del cliente". `registrar_venta`: el tope del empleado es el
  mayor entre `tope_descuento` y el del cliente (más que eso sigue pidiendo autorización). Reparto: `precio_cliente(precio,
  cliente)` en `pedido_fijo_json`, `pedido_para_parada` y `pedido_de_parada`; `salida()` trae `descuento` por parada y lo que se
  agrega en la entrega sale con ese descuento. Las salidas ya armadas conservan sus precios.
- **Unidades por bulto** (`productos.unidades_bulto`, entero ≥ 2; `producto_json` lo manda como `bulto`; `guardar_producto` lo cambia
  solo si viene `bulto`, 0 lo saca). El stock y las ventas siguen en unidades: el bulto es una forma de cargar la cantidad.
  `enBultos(n, bulto)` ("2 bultos + 3") y `cantidadConBultos(texto, bulto)` ("2b", "2 bultos", "2b+3") en ui.js. Vender: en el buscador `b*` (1 bulto) o `2b*` antes del código
  (`separarCantidad`; sin bulto cargado, avisa y van como unidades); en el renglón, el botón completa a 1 bulto si no llega ("→ 1 bulto (12)":
  el producto entra con 1 unidad) y si no suma otro ("+ bulto de 12"; `textoBotonBulto`/`sumarBulto`), y la cantidad en bultos; en
  la cantidad se puede escribir 2b. Entrega del reparto: el mismo botón y 2b. tests/70.
- **El pedido** (etapa 2, base 72, tests/71): es el de Reparto ("+ Pedido", `pedidos_reparto`), para todo negocio con reparto.
  - `numero` (N.º por negocio; lo pone el trigger `pedidos_reparto_numero`, también en los de `crear_envio` y `sumar_pedido_a_salida`).
  - `clave` (uuid del celular): `guardar_pedido_reparto` con una clave que ya está devuelve ese pedido (`repetido`), no anota otro.
  - **Precio fijo:** cada renglón guarda `precio` (el de hoy con `precio_cliente`); al cambiar el pedido, lo que ya estaba conserva el
    suyo y el mismo producto dos veces se suma. `pedido_de_parada` usa ese precio (lo sin precio: pedido fijo, pedidos viejos, envíos
    → el de hoy con el descuento). `pedidos_reparto_json` trae `numero`, `telefono`, `localidad`, `descuento`, renglones con `precio`,
    `bulto` y `codigo`, y `total`.
  - "El primero que salga" (sin recorrido) **puede tener fecha** (se sacó `pedidos_reparto_primero`): lo toma la salida de recorrido de
    ese día (`pedidos_a_salida`: `fecha is null or fecha = s.fecha`) o un envío que lo elija. Sin recorridos, el formulario propone eso.
  - `comprometido()` suma lo pedido sin entregar (pendiente o en la hoja de ruta, hasta rendir): Pedidos a proveedores lo tiene en cuenta.
  - Pantalla (`formPedidoReparto`): precio c/u (con el descuento del cliente; al cambiar de cliente se recalcula lo nuevo), bultos,
    importe por renglón y total. Al guardar, `pedidoAnotado`: 📄 nota de pedido (`pdfNotaPedido` en informes_pdf.js, A4: cliente,
    entrega, renglones con bultos, total, descuento, nota y firmas; "no válido como factura") y 💬 WhatsApp (`whatsappPedido`). Las
    tarjetas de "Pedidos para repartir" muestran N.º, total, quién lo tomó, 📄 y 💬.
    **📤 Compartir** (en el aviso y en la tarjeta, solo si el navegador deja compartir archivos: `sePuedeCompartir`): abre el menú
    de compartir del celular con el PDF adjunto (`pdfNotaPedido(p, ctx, true)` → `entregar`; si no se puede, lo guarda). Las
    librerías se bajan antes (`precargarPdf`) porque el navegador abre el menú solo enseguida del toque.
  - **Sin señal** (pedido nuevo): queda en el celular (`kioscos.reparto.pedidos.<negocio>`, con su clave) y `subirCola` lo sube al volver
    (avisa el N.º); `pintarCola` lo muestra. Para eso se guardan en el celular la lista de clientes (`elegirCliente`) y los recorridos.
    Reparto sin señal tiene "+ Pedido".
- **Bonificaciones en el pedido** (base 74, tests/73), además del descuento fijo del cliente:
  - Por renglón ("🏷️ Bonificar"): un % sobre el precio del cliente, un precio pactado c/u o unidades sin cargo ("12 + 1": un renglón aparte
    del mismo producto con `sin_cargo: true` y precio 0). Del pedido entero: `pedidos_reparto.bonif` (%), que la app ya aplica en el precio
    de cada renglón (manda `base`, el precio antes de esa bonificación). Todo se resuelve en el `precio` final del renglón: la hoja de
    ruta, la entrega, la rendición y la venta no cambian. Cada renglón guarda `lista` (precio de lista al tomarlo).
  - Si el cliente tiene descuento fijo, el formulario avisa que la bonificación es además de ese descuento.
  - **Tope del empleado**: lo bonificado sobre el precio del cliente, por producto y contando lo sin cargo, no pasa `tope_descuento` (el
    de Vender); lo controla `guardar_pedido_reparto` (y la app antes de mandar). Lo que ya estaba en el pedido no se vuelve a controlar:
    la referencia de un producto que ya estaba es lo que se cobraba por unidad.
  - `pedido_de_parada` separa lo sin cargo y lleva `lista`; `marcar_parada` conserva `lista` y `sin_cargo`; `formEntrega` también.
  - Nota de pedido y remito (`tablaConPrecios`, `textoDescuentos`): "lista $X" bajo el precio, SIN CARGO, y al pie "Subtotal a precio
    de lista" y "Descuentos y bonificaciones" (sin el signo "−": la fuente del PDF no lo tiene).
- **Salir con los pedidos** (etapa 3, base 73, tests/72):
  - Reparto → "🚚 Salir con pedidos" (en la sección de pedidos, si hay pendientes sin recorrido; `formSalirConPedidos`): vienen tildados
    los de hoy, los atrasados y los "cuanto antes" (los de otro día, sin tildar), ordenados por localidad y dirección; se acomodan con
    ↑ ↓ y muestra la carga sumada y el total. Sale con `crear_envio` (solo `pedidos`), que deja las paradas en el orden en que vienen.
  - En la hoja de ruta (abierta o rendida): **📄 Hoja de carga** (`pdfHojaDeCarga`: lo que se sube al vehículo, sumado, en bultos y
    unidades con columna para tildar, y qué lleva cada cliente con su importe; firmas Cargó / Controló) y **📄 Remitos** (`pdfRemitos`:
    uno por cliente en su hoja, sin los "no estaba"/"no quiso"; cliente con CUIT/DNI, condición de IVA, dirección; renglones al precio
    de la parada; N.º de pedido; "Recibí conforme" y firmas; "no válido como factura"). Cada parada tiene su "📄 Remito".
  - El bulto y el código salen del catálogo (`paraPdf` en reparto.js). `salida()` trae por parada `localidad`, `doc_tipo`, `documento`,
    `condicion_iva` y el `numero` de sus pedidos.

- **Venta en caliente** (etapa 4, base 75, tests/74): el vehículo sale con mercadería para vender a cualquiera en la calle.
  - Reparto → "🚛 Salir a vender" (siempre): el mismo `formSalirConPedidos(..., vender = true)` con la sección "Carga para vender en la
    calle" (buscar producto, cantidad con bultos; el stock en rojo si no alcanza). `crear_envio` con `carga [{producto_id, cantidad}]`:
    `salidas.carga` = lo de las paradas + lo extra, y **baja del stock al salir** (`mover_vehiculo`, movimiento tipo `vehiculo` con
    `salida_id`; la ficha de stock lo muestra como "Vehículo"). Puede salir sin pedidos ni cliente.
  - `salida()` trae `vehiculo {carga, vuelve, ventas}` (solo con carga); `salidas()` suma lo cobrado en la calle y trae `con_carga` y
    `ventas_calle`. Hoja de ruta: "🚛 En el vehículo" (`enVehiculo`: subió / vendido / para pedidos / queda; rendida: volvió) y las
    ventas en la calle con 📄 Remito (consumidor final si no hay cliente) y Anular (`anular_venta_calle`, solo antes de rendir).
  - **💵 Vender** (`formVentaCalle`): cliente opcional (con su descuento; lo que no paga queda a cuenta) o consumidor final (cobra justo
    el total); solo productos del vehículo y hasta lo que queda libre. `vender_en_calle(salida, p)` guarda en `salida_ventas` (con
    `clave`: repetida devuelve lo mismo); el tope del empleado como en el pedido. **Sin señal**: queda en el celular
    (`kioscos.reparto.ventas.<negocio>`) y `subirCola` la sube; mientras tanto se ve "📶 sin subir".
  - **Rendir** (de a una: `rendir_salidas` no manda lo que volvió): las ventas en la calle salen en la tabla (🛒) y suman; "Lo que volvió
    en el vehículo" pide contar cada producto (`p.vuelve`, obligatorio con carga). `rendir_salida` devuelve toda la carga al stock,
    registra paradas y ventas en la calle con `registrar_venta` (que descuentan el stock como siempre) y lo que falta (carga − vendido −
    volvió) queda como movimiento "Faltante del vehículo" (o sobrante); devuelve `faltantes`. `anular_salida` no deja si hay ventas en
    la calle y devuelve la carga.

## Reparto (módulo reparto: app/js/reparto.js)
- **Recorridos** (`recorridos`, sección **Reparto**): nombre (zona), días de visita (`dias` 1 lunes … 7 domingo), repartidor
  (opcional, un usuario). Arriba dice cuáles tocan hoy. Adentro, sus **clientes en orden de visita** (`recorrido_clientes.orden`;
  `ordenar_recorrido` reemplaza la lista entera: agregar, sacar, ↑ ↓). Crear, editar y ordenar: solo el dueño. Un cliente puede
  estar en varios recorridos.
- **Pedido fijo** (`pedidos_fijos`, "lo de siempre"): lo que se le lleva al cliente en cada visita. Lo anota cualquiera, desde el
  recorrido o desde la ficha del cliente (`repartoDelCliente`: en qué recorrido está, en qué lugar, y su pedido). tests/48.
- **Hoja de ruta** (`salidas`, `salida_paradas`): "Salir" en un recorrido de hoy (`crear_salida`; si ya hay salida de ese recorrido
  ese día, devuelve la misma) arma una parada por cliente, en orden, con su pedido fijo (`pedido`: arma la **carga**; `items`: lo que se
  deja, arranca igual). En el celular cada parada se marca (`marcar_parada`, cualquiera, mientras la salida esté abierta; deja la
  parada como se manda): entregado (cantidades, envases si el negocio tiene el módulo, efectivo y transferencia; el resto queda a cuenta)
  / no estaba / no quiso / volver a pendiente. `agregar_parada`: un cliente fuera del recorrido. Pantalla con dirección (Google Maps),
  teléfono y WhatsApp, lo que debe el cliente y los totales. **Sin señal:** la salida se guarda en el celular
  (`kioscos.reparto.salida.<negocio>.<id>`) y cada parada marcada va a una cola (`kioscos.reparto.cola.<negocio>`, una por parada) que se
  sube sola al volver la señal (evento online y cada 30 s); reintentar no duplica. tests/49.
- **Reparto sin señal (todo guardado de antemano):** `prepararReparto(ctx)` (reparto.js; lo llama app.js al entrar, con o sin internet)
  arranca la cola y, con señal, `sacarFoto` guarda en el celular la pantalla de Reparto (`kioscos.reparto.foto.<negocio>`: recorridos,
  `salidas()`, `pedidos_reparto()` y la hora), **cada hoja de ruta abierta completa** (hasta 30, `salida(id)`; borra las guardadas que ya no
  están abiertas si no tienen nada sin subir), los clientes (cada 30 min) y los envases (`cargarParaVender`, también en
  `kioscos.envases.<negocio>`). Se repite cada 5 minutos y al abrir Reparto con señal. Así el repartidor no tiene que abrir nada antes de
  salir: alcanza con tener la app abierta con señal un momento.
  Sin señal (`sinSenalYa`: `navigator.onLine` falso o `sc.estaSinConexion()`; no se espera a la base), Reparto se ve **igual que con señal**
  con la foto (`fotoConLoLocal`: encima, lo marcado y vendido en el celular, y las hojas abiertas después de la foto) y el aviso "Sin señal: lo
  que ves es de las HH:MM" con Reintentar (`forzarRed`). Los botones que necesitan la base llevan `data-red` y quedan desactivados (salir,
  envío, rendir, cambiar o cancelar un pedido…). Se puede abrir cada hoja, vender en la calle, marcar paradas y anotar pedidos.
  **Lo que la base rechaza al subir** (por ejemplo, "Esa hoja de ruta ya se rindió" desde la PC) no se descarta: va a
  `kioscos.reparto.rechazos.<negocio>` y Reparto avisa "⚠️ N cosas no se pudieron subir" con "Ver" ("Volver a intentar" o anotarlas a mano
  y sacarlas). No cuentan como rechazo (`paraDespues`: quedan en la cola) los errores de red, de PIN vencido ni un "permission denied" a
  secas (`sinCuenta` de `traducir`: el pedido llegó sin la sesión de la cuenta, por ejemplo recién vuelta la señal).
  Si la última sección usada en ese aparato fue Reparto (`kioscos.seccion`), la app abierta sin internet arranca en Reparto, no en Vender.
  `llamar` y `funcion` (base.js) cortan enseguida con `navigator.onLine === false` (`sinRed`): antes, la renovación de la sesión de Supabase
  insistía unos 30 s por pedido.
- **Pedidos ocasionales** (`pedidos_reparto`, "traeme 3 bidones el jueves"; cualquiera, desde Reparto → "+ Pedido" o la ficha del
  cliente): cliente, recorrido (si no se dice, el único del cliente), fecha (tiene que ser un día del recorrido) o el próximo reparto,
  productos y nota. Al salir (`crear_salida` → `pedidos_a_salida`) entran a la hoja de ruta: se suman al pedido fijo del cliente
  (`pedido_de_parada`) o el cliente aparece como parada nueva al final; entran en la carga. Con la salida ya armada, entran en el
  momento (si el repartidor no pasó por ese cliente). Cambiar o cancelar: mientras la parada esté pendiente (`rearmar_parada`: si el
  cliente estaba solo por el pedido, se saca la parada). Al rendir o anular (trigger `salidas_pedidos`): entregado si la parada se
  entregó; si no, vuelve a pendiente como "próximo reparto". La hoja de ruta muestra el pedido y su nota en la parada. tests/52.
- **Ubicación** (`clientes.lat/lng`, `salida_paradas.marcada_lat/lng/precision`): en la hoja de ruta, "📌 Guardar ubicación" (en la puerta
  del cliente: el GPS del celular → `ubicar_cliente`, cualquiera; null borra). Con ubicación, "🧭 Cómo llegar" va al punto exacto.
  "🗺️ Ruta" abre Google Maps con las paradas pendientes en orden (hasta 10: el máximo de Google; coordenadas o, si no, la dirección),
  sin librerías ni cambios de CSP. Al marcar una parada se encola sin esperar, y si el navegador da la posición (permiso del
  repartidor; nunca de forma continua) se vuelve a mandar con `ubicacion`; en la rendición, 📍 al lado del cliente muestra dónde se
  marcó. Sin permiso o sin GPS, todo funciona igual. tests/53.
- **Envío rápido** (`crear_envio`, Reparto → "🚚 Envío rápido"): una salida **sin recorrido** (`recorrido_id` null; varias por día) para
  llevar algo ya: repartidor, cliente y lo que lleva (se anota como un pedido de ese envío) y los pedidos pendientes que se tilden (los
  del cliente vienen tildados; los "para el primero que salga" se sugieren). Después es una salida como cualquiera (marcar, + Cliente,
  rendir). **"Para el primero que salga"**: pedido sin recorrido ni fecha (`guardar_pedido_reparto` con `primero: true`); entra solo
  en la próxima salida de recorrido que se arme (`pedidos_a_salida`), o en un envío si se lo elige; si no se entregó, vuelve a pendiente.
  tests/56.
- **Rendición** (`rendir_salida`, solo el dueño, con su turno de caja abierto y sin paradas pendientes): las entregas del reparto **no**
  pasan por la caja en el momento (el turno es de quien está en el local); al rendir, cada parada entregada se registra como **venta del
  cliente** con `registrar_venta` (la `clave` de la parada: no se registra dos veces): lo que dejó al precio de la parada, **sin
  promociones** (`p_sin_promos` con todas: se cobró lo que dice la hoja), sus envases (`p_envases`; el depósito o la venta del envase
  como renglones, `cargos_envases_parada`), y los pagos: efectivo, "Transferencia" (tiene que estar entre las formas de pago) y el resto
  **Fiado** (`p_forzar_limite`). Lo cobrado de más va a la cuenta del cliente (`cobrar_cliente`). Se anota el **efectivo que entregó**
  el repartidor y la diferencia contra lo esperado. `anular_salida`: una salida sin entregas. Pantalla: "Rendir" en la hoja de ruta
  (dueño): por cliente, mercadería que salió / entregó / vuelve, envases (llenos que dejó, vacíos que trajo) y el efectivo. tests/50.
  **Falta rendir** (base 60, tests/57): hasta rendir, lo entregado no está en la cuenta del cliente, así que se avisa: el pedido trae
  `parada` (el estado de su parada) y dice "entregado · falta rendir", sin Cambiar/Cancelar ni otro botón; la tarjeta de la
  hoja de ruta abierta tiene "Abrir ›" y, con todo marcado, "✔ Todo marcado: falta rendir"; la ficha del cliente muestra lo entregado
  sin rendir (`reparto_sin_rendir`: qué, cuánto y cuánto a cuenta).
  **Rendir juntas** (base 61, tests/58): con 2 o más hojas con todo marcado, "Rendirlas juntas ›" en Reparto. Se agrupan por
  repartidor y se cuenta el efectivo de cada uno una vez: `rendir_salidas({ grupos: [{ ids, efectivo_contado }], notas })`, todo o
  nada; reparte lo contado entre sus hojas en orden (a cada una lo suyo mientras alcance, el resto a la última) y llama a
  `rendir_salida` por cada una. "+ Sumar un cliente a esta hoja de ruta" (`agregar_parada`) está al pie de la hoja, no junto a Rendir.
  **En la calle** (base 62, tests/59): Reparto separa las hojas abiertas en "🛵 En la calle ahora" (con paradas sin marcar) y "Para
  rendir". "+ Sumarle un pedido" (o, en "+ Pedido", la opción "🛵 … En la calle ahora") llama a `sumar_pedido_a_salida`: crea el pedido
  "para el primero que salga" y lo mete ya en esa hoja (agrega la parada al final si no estaba; si ya pasó por ese cliente, no). La hoja
  de ruta abierta se vuelve a leer cada 45 s (con señal y sin ventana abierta, respetando la cola) y lo nuevo se resalta (🆕) y se avisa:
  en pantalla, vibración y, si se dio permiso ("🔔 Avisarme"), notificación del celular (por el service worker).

## Factura electrónica (ARCA): cómo se trabaja
- Se trabaja **sobre `main` y el proyecto de siempre**, como el resto de la app: cada cambio en su rama y su PR hacia `main`. (Hasta
  diciembre de 2026 se hizo en la rama larga `factura-electronica`, con un proyecto de Supabase aparte, "Kioscos pruebas FE"; se dejó.)
- Está **apagada**: ningún negocio tiene el módulo y solo habla con ARCA de homologación, así que **no hay que prendérselo a un negocio
  real** hasta la etapa de producción. Se prueba en el **Negocio de prueba** (con el módulo prendido desde el panel) y en /prueba/.
- `pruebas.yml` la prueba en la base temporal (ver "Pruebas"); `base.yml` y `funciones.yml` la publican al unir a `main`.
- La CLI de Supabase nunca con `supabase link`: siempre con `--db-url` o `--project-ref` explícitos.

## Factura electrónica (ARCA)
- Módulo **`factura_electronica`** (lo prende CarMa-Soft; ningún rubro lo trae, y cambiar el rubro lo saca como a los demás) y, además,
  el dueño la activa (`fe_config.activa`, apagada de fábrica). Sin el módulo no se ve nada. **Nunca frena el cobro.**
- **Solo homologación:** el `check` de `fe_config`, `fe_certificados` y `fe_tickets` no acepta otro entorno, y las direcciones de
  producción no están en el código.
- **Tablas sin ningún permiso** (ni para `service_role`): `fe_config` (datos fiscales, qué viene marcado al cobrar), `fe_certificados`
  (un pendiente y un activo por negocio) y `fe_tickets` (el ticket de acceso). Nada fiscal va en `config`: `datos_inicio` la devuelve
  entera a todos los usuarios.
- **Función `arca`** (`supabase/functions/arca` + `_shared/arca/`): el permiso lo da `fe_permiso()` llamada como el usuario (dueño con el
  módulo); lo demás, con las `fe_srv_*` (solo `service_role`). Acciones: `generar_pedido`, `cargar_certificado`, `probar`.
  `cripto.ts`: clave RSA 2048 (WebCrypto), CSR, control del certificado y firma CMS con SHA-256 (`node-forge`, versión fija).
  `soap.ts`: WSAA y wsfev1. Pruebas con respuestas simuladas: `deno test --deny-net supabase/functions/_shared`.
- **La clave privada se genera en el servidor y nunca sale:** se guarda cifrada (AES-256-GCM) con el secreto `ARCA_CLAVE_MAESTRA`
  (32 bytes en Base64, en Supabase → Edge Functions → Secrets), atada al negocio y al certificado. Sin ese secreto no se recupera: hay
  que pedir otro certificado. El ticket también va cifrado. `ORIGENES_EXTRA` (opcional): orígenes permitidos además de los publicados (por ejemplo, un servidor local).
- **Ticket de acceso:** dura 12 horas y se reutiliza; lo pide una sola llamada a la vez (`fe_srv_ticket`: vigente / pedir / esperar) y
  después de un error se esperan 60 segundos. El TRA va sin `source` ni `destination` y con la hora 5 minutos atrás.
- Renovar: un pedido nuevo no toca el certificado en uso; recién al cargar el nuevo se reemplaza y se descarta el ticket.
- Pantalla: `factura_config.js`, desde Ajustes. Pruebas: `tests/90_fe_config.sql`.
- **Facturar una venta (Factura C, tipo 11; monotributo o exento):** no se tocó `registrar_venta` ni hay disparadores nuevos. La ventana de
  cobro de Vender muestra Ticket / Factura (`enCobro` de `factura.js`; null con la factura apagada); lo elegido se anota en la PC con la
  clave de la venta (`anotar`, localStorage `kioscos.fe-cola.<negocio>`) y después de registrarla se pide (`fe_pedir`) y se emite
  (`facturar`, sin esperar). Si la venta se hizo sin conexión, se pide cuando ya subió. Cada minuto se reintenta lo pendiente (sin `pg_cron`).
  `enVenta` (detalle de la venta, en Caja): Facturar, Reintentar, Corregir, Imprimir. Puede facturar cualquier usuario.
- **Cola `fe_comprobantes`:** pendiente → enviando → autorizado / rechazado (cancelado: la venta se anuló antes). Una por venta; una sola
  `enviando` por punto de venta y tipo; el número se guarda **antes** de pedir el CAE. `emitir.ts` decide qué hacer: si no se sabe qué pasó
  queda `enviando` y se consulta por su número (`FECompConsultar`) antes de repetir; cada intento lleva su marca (`toma`). Por eso **el punto
  de venta tiene que ser exclusivo de la app**. Pruebas de los cortes: `emitir_test.ts`.
- Se factura lo que queda de la venta (menos lo devuelto), con fecha de hoy; `detalle.ajuste` son los descuentos y recargos. Una anulada no.
  Receptor: consumidor final (99, condición 5), DNI o CUIT; con cliente propone los de su ficha (`fe_cliente` → `cliente_fiscal`: la
  factura **solo lee** la ficha, que es el único lugar de esos datos). Desde
  `fe_parametros.tope_sin_identificar` ($10.000.000; lo cambia CarMa-Soft en su panel) es obligatorio identificarlo.
- `impresion_fe.js`: la factura en el ancho del ticket, con CAE y QR (`textoQr`, especificación v1). En homologación dice "SIN VALOR FISCAL".
  Pruebas: `tests/91_fe_factura_c.sql`.
- **Impuestos de los productos**: `fe_productos` (IVA: alícuota, `exento` o
  `no_gravado`; internos incluidos en el precio, en % o por unidad). Sin fila o `iva` null = sin definir: vale `fe_config.iva_defecto` (21 de
  fábrica; también para Varios). No toca `productos` ni `guardar_producto`. `fe_guardar_impuestos({ ids, iva?, internos? })` cambia solo lo
  que viene, todo o nada. `factura_impuestos.js`: en la ficha (`enFicha`) y a muchos (`boton` → Productos → 🧾 Impuestos); solo el dueño de un
  negocio con el módulo y condición responsable inscripto. Pruebas: `tests/93_fe_impuestos.sql`.
- **Alícuotas** (`fe_alicuotas`) y **tope** para no identificar (`fe_parametros`): iguales para todos los negocios; los mantiene CarMa-Soft desde su panel
  (admin.html → Factura electrónica, `admin_fe.js`, `plataforma_fe_*`), sin programar ni publicar. Una nueva (porcentaje y código de ARCA) sale sola en las
  pantallas; `ofrecer = false` = no se elige más. **Reemplazo con fecha** (`fe_alicuotas_cambios`): `fe_alicuota_vigente(codigo, dia)` aplica los
  reemplazos en orden de fecha, sin tocar los productos; `fe_calcular` usa el **día de la venta**. Las facturas hechas y sus notas no cambian, y los
  precios de venta tampoco. "Probar la conexión" avisa si no son las mismas que las de ARCA. Las listas de Compras (`ALICUOTAS` de compras.js y
  facturas.js) son aparte. Pruebas: `tests/98_fe_panel.sql`.
- **Factura A (1) y B (6)**, de los responsables inscriptos: A con CUIT a condición 1, 6, 13 o 16 (pide razón social y domicilio); B a los demás
  (`fe_pedir` decide; `letraDe` en factura.js es solo para mostrarla). `fe_calcular` saca el neto y el IVA por alícuota del total cobrado: los
  descuentos y recargos se reparten entre los renglones y **siempre** neto + IVA + exento + no gravado + tributos = total. Cada renglón guarda
  su alícuota en `detalle` al pedirla: si cambia el producto, la factura no. Internos (`fe_config.internos_modo`, sin valor de fábrica: sin
  elegirlo no se activa): `informar`, `no_gravado` o `tributo` (4). Impresión: A netos con IVA por alícuota (y la leyenda a monotributistas);
  B con el bloque de Transparencia Fiscal. No está la A con leyenda de retención (51). Pruebas: `tests/94_fe_ab.sql`.
  Sus notas (`fe_importes_nota`) comparan **por alícuota**, con las de la factura; los centavos de redondeo en contra se acomodan en la
  alícuota mayor y el total es exacto. Pruebas: `tests/95_fe_notas_ab.sql` (`pruebas.cuadra_ab`).
- **Notas de crédito C (13), A (3) y B (8), sin disparadores:** se compara *facturado − ya acreditado − lo que queda de la venta* (`fe_falta_acreditar`)
  y por la diferencia `fe_revisar_notas` encola la nota (asociada con `asociado_id` → `CbtesAsoc`, mismo receptor). La app la llama al
  devolver o anular (`revisarNotas` en caja.js, sin esperar) y cada minuto: da igual si la devolución fue antes de facturar, mientras se
  emitía, sin internet o con la factura apagada. Una rechazada cuenta como acreditada (no se crea otra): se reintenta con
  `fe_reintentar_nota`. Si el negocio cambió de CUIT no se emite. `devoluciones` guarda cuáles ya tuvo en cuenta cada comprobante (para los
  renglones). `fe_de_venta` trae la factura con sus `notas`. Pruebas: `tests/92_fe_notas_credito.sql` (`pruebas.cuadra_fe`).
- **Comprobantes** (`comprobantes.js`, sección del menú con el módulo): todas las facturas y notas, de cualquier turno (`fe_listar`: con texto busca
  en todas las fechas; los totales, solo del dueño; `fe_comprobante`: uno con los relacionados). La usan todos. **Caja:** `enLista` agrega la columna
  Comprobante a la lista del turno (`fe_de_ventas`). **Hoy:** `enInicio` avisa al dueño de rechazados, pendientes y certificado por vencer
  (`fe_resumen`). Pruebas: `tests/96_fe_listas.sql`.
- **Registro de ARCA** (`fe_registro`, un año; solo el dueño, `registro_arca.js`: Comprobantes → Registro de ARCA, y el historial de cada comprobante):
  `_shared/arca/registro.ts` envuelve el pedido HTTP (`conRegistro`) y anota cada llamada con `fe_srv_registrar`, sin esperar y sin frenar nada si falla.
  Guarda lo enviado (sin `Auth`) y lo recibido; del ingreso, solo el resultado. El token, la firma, el certificado y la clave no entran: los saca
  la función y la tabla los rechaza con un `check`. Una llamada nueva a ARCA tiene que usar ese `pedir`. Pruebas: `tests/97_fe_registro.sql`, `registro_test.ts`.
- **Tickets pendientes de facturar** (`pendientes.js`, Comprobantes → Pendientes de facturar; `fe_tickets`): las ventas sin factura desde que el negocio
  la activó (`fe_config.pendientes_desde`). Se elige una (se factura como siempre, `fe_pedir_venta`) o varias: factura **armada** (`fe_comprobantes.armada`,
  `fe_comprobante_ventas` con cómo era cada ticket; `venta_id` es la primera), con `fe_para_armar` y `fe_armar`. Cada ticket, en una sola factura
  (`fe_factura_de`). Los renglones llevan lo cobrado de verdad y el IVA del día de la venta (`fe_ticket`); al imprimir se juntan los iguales (`juntar`). Si un
  ticket cambia antes de emitir, se cancela y vuelven a pendientes; rechazada se corrige (`reemplaza`) o se suelta (`fe_soltar`). El ticket manda en todo lo demás: nada de esto toca ventas, caja, stock ni cuentas. Pruebas: `tests/99_fe_tickets.sql`.
  **Cambiar renglones** (solo el dueño, lo controla la base): `fe_armar` recibe `cambios` { id del renglón: { nombre, cantidad, precio, sacar } }; lo sacado se da
  por no facturable y el IVA no cambia. Qué decía y qué se facturó queda en `fe_comprobantes.cambios` (lo ve el dueño, en el detalle; `editada` en las listas).
  **Tickets no facturables** (`fe_descartes`: `fe_descartar`, `fe_recuperar`, dueño). Pruebas: `tests/99_fe_tickets_editar.sql`.
  **Sus notas de crédito** las arma el dueño (`notas_armadas.js`, en el detalle del comprobante: `fe_para_acreditar`, `fe_acreditar_armada`): renglones, cantidades e
  importes hasta lo que queda de cada uno, con el IVA de la factura. Si un ticket cambia después de facturado (`fe_cambiados`) se avisa en Hoy y en la venta hasta que
  se hace la nota o `fe_sin_nota`; una que no salió se cancela (`fe_cancelar_nota`). Acreditada por el total, `fe_liberar` devuelve los tickets a pendientes
  (`liberada`: deja de ser la factura de esas ventas). **Reporte** (`fe_reporte`, dueño): lo vendido por estado y los comprobantes emitidos. Pruebas: `tests/99_fe_tickets_notas.sql`.
