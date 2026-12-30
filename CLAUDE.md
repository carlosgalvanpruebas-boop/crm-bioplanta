# CRM Agrotienda Bioplanta

Contexto para cualquier sesion de Claude que trabaje en este repositorio. El contexto completo y detallado (historial de fases, decisiones, diseno) vive en el Project de claude.ai "CRM AGROTIENDA BIIOPLANTA" -- este archivo es un resumen operativo para no tener que releer todo eso antes de tocar codigo.

## Que es esto
Sitio interno + publico para Agrotienda Bioplanta (dos sedes: Chigorodo y Belen de Bajira). Unifica mostrador, administrativo, gerencia, proveedores y listado de precios publicos. Usuario principal: Carlos Burgos (Coordinador Comercial, Super Admin), no tecnico -- todo el flujo esta pensado para que el no dependa de git/terminal directamente.

## Arquitectura
- Frontend: HTML/CSS/JS estatico, un archivo por pantalla, sin build ni framework ni dependencias de npm (salvo las funciones serverless). Paleta de marca en variables CSS: verde #4F7C5A (primario), vino #984745 (secundario/alerta), beige #E6CEAB (terciario/neutro).
- Backend/datos: Supabase (Postgres + Auth + Storage), con RLS en casi todas las tablas. Funciones auxiliares clave: es_super_admin(), mi_sede(), tiene_permiso(modulo::smallint, nivel), tiene_submodulo(modulo::smallint, sub), sede_visible().
- Funciones serverless (carpeta api/): usan la service_role key de Supabase (nunca en el codigo, solo como env var en Vercel) para operaciones que el navegador no puede hacer (gestion de usuarios, cargas masivas de inventario/ventas/cartera).
- Despliegue: GitHub -> Vercel, deploy automatico al hacer push a main. Repo: github.com/carlosgalvanpruebas-boop/crm-bioplanta (publico). Sitio: crm-bioplanta.vercel.app.
- Fuente de verdad comercial: SAP Business One. La sincronizacion automatica con SAP no existe todavia -- todo se carga manualmente subiendo Excels exportados de SAP desde pantallas propias del CRM (cargar-informacion.html y afines).

## Convenciones importantes (aprendidas a las malas -- no repetir estos bugs)
- tiene_permiso(...)/tiene_submodulo(...) en cualquier policy de RLS: el numero de modulo SIEMPRE con ::smallint, si no Postgres no encuentra la funcion.
- inventario tiene una fila por (codigo_sap, sede), no una por producto. Cualquier vista, calculo o escritura pensada "por producto" debe agrupar/actualizar por codigo_sap, nunca por id de fila -- si no, el cambio queda aplicado solo a una sede. Ya paso con precios.html y con el ajuste manual de minimo/maximo en analisis-inventario.html.
- Clasificacion de que articulos son de la agrotienda (vs. otras lineas de negocio que comparten el mismo SAP): por articulo, no por grupo -- un articulo es de agrotienda si tiene stock > 0 en el almacen "AGROTIENDA CHIGORODO" o "AGROTIENDA BAJIRA". El nombre del grupo SAP no es un filtro limpio por si solo.
- CREATE OR REPLACE VIEW en Postgres solo permite agregar columnas al final de la lista, nunca insertarlas en medio ni reordenarlas (error 42P16).
- Antes de escribir RLS o insertar en una tabla real ya existente (heredada de un desarrollo anterior en Firebase/Netlify), revisar information_schema.columns y tambien los CHECK constraints con pg_get_constraintdef -- varias tablas reales (tareas, por ejemplo) tienen reglas mas estrictas de lo asumido.
- El repo es publico: se puede leer cualquier archivo actual con curl https://raw.githubusercontent.com/carlosgalvanpruebas-boop/crm-bioplanta/<rama-o-commit>/<archivo> sin credenciales.
- **Supabase/PostgREST tiene un tope de filas por consulta a nivel de proyecto (tipicamente 1000), que un `.limit()` mas alto pedido desde el cliente NO puede superar** (no da error, simplemente devuelve menos filas de las pedidas). Bug real detectado en 1.3 (resumen-venta.html): un `.select(...).order('fecha',{ascending:false}).limit(20000)` solo devolvia las ~1000 filas mas recientes, perdiendo meses completos del historico (agosto mostraba 54M en vez de ~934M reales). Cualquier consulta que pueda superar ~1000 filas (ventas, inventario si crece, etc.) debe traerse en paginas con `.range(desde, desde+PAGINA-1)` en un bucle hasta que una pagina vuelva incompleta -- no confiar en un solo `.limit()` alto.
- `sap_prefijos_excluidos` (exclusion de codigos SAP de otras areas del negocio, mismo centro de costo): la columna `prefijo` acepta tanto un prefijo de letras (ej. TUZAP, ACECRUDO -- excluye todo el grupo) como un codigo SAP completo exacto (ej. SER_04 -- excluye solo ese sub-codigo, sin arrastrar a SER_01/03/05/10/12). La funcion `estaExcluido()` (en api/cargar-ventas.js y carga-inventario.html) revisa primero coincidencia exacta y despues prefijo de letras -- no volver a usar solo `prefijoDe()` para esto.
- Grupos completos ya excluidos en `sap_prefijos_excluidos` (prefijo de letras): NOLI, SEM, AGROLAB (Fase 19), TUZAP, ACECRUDO, SER (Fase 30/31 -- Carlos confirmo excluir TODA la familia SER_xx, no solo SER_04/SER_06, porque son servicios de otra area aunque compartan centro de costo).
- "CAREPA" como centro de costo (OcrCode) en ventas es el nombre antiguo de la sede de Chigorodo antes de un traslado (confirmado por Carlos, sep-2026) -- se mapea a 'Chigorodo', no es una tercera sede ni hay que excluirlo.
- Los scripts SQL que Carlos debe correr manualmente en el SQL Editor de Supabase (no hay ejecucion directa de SQL disponible desde aqui) viven en sql/, uno por fase (ver esquema-supabase.md en el Project de claude.ai para el historial completo de fases anteriores, que no se guardaron como archivos).

## Estado (ver esquema-supabase.md y vision-general-proyecto.md en el Project de claude.ai para el detalle completo)
- Modulo 1 (Mostrador) y 2 (Administrativo): funcionales en produccion, incluyendo 1.3 (Resumen de venta) y 2.3 (Registro de ventas, Fase 34).
- Modulo 3 (Gerencia): solo wireframe, bloqueado en parte por datos que debe entregar contabilidad (PyG, umbrales de riesgo).
- Modulo 4 (Proveedor) y 5 (Precios): publicos, funcionales.
- Modulo 6 (Portal de pedidos de clientes): pausado a peticion de Carlos.
- Bug conocido de mayor prioridad (ver revision-diseno-crm.md): precios.html/listado_precios_publico puede mostrar productos duplicados con precios distintos cuando no se agrupa por codigo_sap -- revisar si sigue vigente antes de tocar ese modulo.
- Sincronizacion automatica con SAP: pendiente de construir (Service Layer / DI API / exportacion programada) -- es el mayor bloqueo tecnico del proyecto.

## Fase 34 (13/14-sep) -- rediseno visual, login Microsoft, notificaciones por correo
- Rediseno visual: se agrego un bloque CSS aditivo (tipografia Inter via Google Fonts, sombras/bordes mas suaves en `.card`/`.ind`, transiciones, y un ajuste de mobile con `.card{overflow-x:auto}` para que las tablas se puedan desplazar horizontalmente sin recortarse) al final del `<style>` de las 23 paginas que comparten el mismo sistema de diseno (buscar el marcador `--v1:#33513a` para identificarlas). No se toco JS ni estructura HTML, solo CSS -- si se necesita ajustar el look de nuevo, buscar el comentario `Fase 34: refinamiento visual profesional + mobile` en cada archivo.
- Login con Microsoft: boton "Continuar con Microsoft" listo en `login.html` (usa `sb.auth.signInWithOAuth({provider:'azure'})`), pero requiere que Carlos (o el admin de M365 de Bioplanta) registre una app en Azure AD/Entra ID y active el proveedor Azure en Supabase -- pasos exactos en `docs/activar-login-microsoft.md`. Mientras no este activado, el boton muestra el error de Supabase sin romper el login normal. Importante: solo es una segunda forma de entrar a una cuenta que YA tiene perfil creado en Panel de Accesos, no crea perfiles nuevos automaticamente.
- Notificaciones de tareas por correo: nueva funcion `api/notificar-tarea.js`, llamada desde `tareas.html` justo despues de insertar en `tarea_asignados`. Usa Resend (`RESEND_API_KEY` en Vercel, mas `EMAIL_FROM` opcional) para enviar un correo a cada persona asignada. El correo real de cada persona vive solo en `auth.users` (la tabla `perfiles` no tiene columna de correo) -- por eso la funcion usa `sbAdmin.auth.admin.getUserById(perfil_id)` con la service_role key, igual patron que `api/gestion-usuarios.js`. Es "best effort": si Resend falla o falta la API key, la tarea igual queda creada en el tablero (tareas.html ignora el resultado de esta llamada salvo para loguearlo en consola).

## Flujo de trabajo
Antes de este archivo, el flujo era: Claude entrega el HTML completo -> Carlos lo pega a mano en GitHub (arrastrar y soltar) -> Vercel despliega. Eso causo incidentes (archivos pegados con contenido equivocado, archivos duplicados). Ahora el repo esta clonado localmente en el computador de Carlos y Claude puede editar archivos y hacer git commit/git push directamente -- evitar volver al flujo de copiar/pegar salvo que Carlos lo pida explicitamente.

## Seguridad (29-dic-2026)
- Lista de revision: `revisar-antes-de-lanzar.md`. Funciones nuevas en `api/` usan `exigirEquipo` y `responderFallo` de `api/_seguridad.js`; pantallas nuevas usan `esc()`, `msjError()` y cargan `comun.js`.
- Tablas nuevas: RLS + regla por `puede(modulo, array['submodulo'])`, `administra_datos()` o `es_admin_activo()` (fase57).
- Dominios externos nuevos (librerias, imagenes, APIs) hay que agregarlos al Content-Security-Policy de `vercel.json` o el navegador los bloquea.
- Las cotizaciones son privadas: se abren con enlace temporal (`data-adjunto`), nunca con la URL publica.

## Diseno (30-dic-2026)
- Colores, letra y encabezados viven en `tema.css`, que cada pantalla carga al final del `<head>`. Pantalla nueva: copiar los tres `<link>` de otra y usar las variables (`--verde`, `--negro`, `--arena`, `--cemento`, `--vino`).
- `--vino` (rojo) es SOLO para alertas: vencidos, negativos, agotados, errores y eliminar. Lo pendiente sin urgencia va en `--arena`.
- `body class="acceso"`: portada, login y cambio de clave. `class="hub"`: menu. `class="publica"`: precios, proveedor y politica.
