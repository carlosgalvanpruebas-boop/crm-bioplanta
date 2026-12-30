# Revisar antes de lanzar

Lista de 25 puntos para repetir antes de cada cambio grande y al menos una vez cada tres meses. Marca cada casilla solo después de comprobarlo.

Última revisión: 29 de diciembre de 2026.

## Los 7 obligatorios

- [ ] **1. Claves fuera del código.** Buscar `sb_secret_`, `service_role`, `re_` y `eyJ` en el repositorio. En los HTML solo puede aparecer `sb_publishable_…`, que es pública. Las secretas viven en Vercel → Settings → Environment Variables.
- [ ] **2. Permisos en todas las tablas (RLS).** En Supabase → SQL Editor, esta consulta debe salir vacía:
  ```sql
  select relname from pg_class where relnamespace = 'public'::regnamespace and relkind = 'r' and not relrowsecurity;
  ```
  Toda tabla nueva lleva RLS y regla propia en el mismo script.
- [ ] **3. Panel de administración.** Entrar a `/admin` sin sesión lleva al acceso. Con un usuario de mostrador no muestra datos. Cada función de `api/` empieza con `exigirEquipo`.
- [ ] **4. Inyección SQL y XSS.** Todo texto que se pinta en pantalla pasa por `esc()`. Prueba: registrar un cliente con nombre `<img src=x onerror=alert(1)>`; se ve como texto y no sale ningún aviso.
- [ ] **5. Claves fuera de GitHub.** `.gitignore` incluye `.env`, Excel y copias. `.env.example` solo tiene nombres.
- [ ] **6. Límite de intentos.** Supabase → Authentication → Rate Limits revisado. Captcha activo (ver abajo). Registro de usuarios apagado: Authentication → Sign In / Providers → "Allow new users to sign up" en gris.
- [ ] **7. Ley 1581 de 2012.** La política abre y tiene NIT, dirección y teléfono. Nada viene premarcado. Sin autorización no se guarda. En Base de datos clientes → "Datos y autorización" se ve quién, cuándo y qué versión.

## Los otros 18

- [ ] **8. Sesiones.** Se cierran solas tras 2 horas sin uso (`comun.js`).
- [ ] **9. Contraseñas.** Mínimo 10 con letras y números, también en Supabase → Authentication → Providers → Email.
- [ ] **10. Recuperación de contraseña.** El enlace llega, funciona una sola vez y cierra las otras sesiones.
- [ ] **11. Permisos por rol.** Entrar con un usuario de Bodega: no ve ventas, cartera ni clientes.
- [ ] **12. CORS.** Las funciones de `api/` no agregan `Access-Control-Allow-Origin`.
- [ ] **13. Encabezados de seguridad.** `vercel.json` publicado. Comprobar en securityheaders.com.
- [ ] **14. HTTPS.** Entrar con `http://` pasa solo a `https://`.
- [ ] **15. Copias de seguridad.** Hay una copia de esta semana y pesa más que cero.
- [ ] **16. Prueba de restauración.** Cada tres meses se restaura en un proyecto aparte y se cuentan las filas de `ventas`.
- [ ] **17. Registros sin datos personales.** Vercel → Logs no muestra cédulas, teléfonos ni claves.
- [ ] **18. Errores sin detalles internos.** Los mensajes no nombran tablas ni columnas (`msjError`, `responderFallo`).
- [ ] **19. Archivos.** Un `.exe` y uno de más de 10 MB se rechazan. El enlace de una cotización copiado en una ventana privada deja de abrir a los 5 minutos.
- [ ] **20. Dependencias.** `npm audit` da 0. Las librerías del navegador tienen versión fija y `integrity`.
- [ ] **21. Actualizaciones.** Cada tres meses se sube la versión, se recalcula `integrity` y se prueba en local.
- [ ] **22. Pruebas separadas de producción.** Nunca se prueba con clientes reales.
- [ ] **23. Borrado seguro.** Solo el administrador o Módulo 2 completo borra clientes o tareas, y queda en `registro_seguridad`.
- [ ] **24. Exportaciones.** Solo baja archivos quien tiene permiso del módulo, y queda anotado.
- [ ] **25. Enumeración de usuarios.** El acceso dice lo mismo si falla el correo o la clave. La recuperación también.

## Activar el captcha (gratis)

1. Crear cuenta en dash.cloudflare.com → Turnstile → Add widget. Dominio: `crm-bioplanta.vercel.app`. Modo: Managed.
2. Copiar la **clave del sitio** (pública) en `login.html`, línea `const TURNSTILE_SITEKEY = '';`, y publicar.
3. Comprobar que el cuadro aparece en el acceso. Solo entonces, en Supabase → Authentication → Attack Protection → Enable Captcha, elegir Turnstile y pegar la **clave secreta**.

El orden importa: si se activa en Supabase antes de publicar el paso 2, nadie puede entrar.

## Si se filtra una clave

1. Supabase → Settings → API Keys: crear una clave secreta nueva.
2. Vercel → Settings → Environment Variables: reemplazar `SUPABASE_SERVICE_ROLE_KEY` y volver a publicar.
3. Comprobar una carga y borrar la clave anterior en Supabase.
4. Si hubo acceso a datos personales, avisar a la Superintendencia de Industria y Comercio.

## Quién hizo qué

```sql
select en, quien, accion, tabla, detalle from registro_seguridad order by en desc limit 100;
```
