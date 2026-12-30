// ============================================================
// FUNCIÓN SERVERLESS — Panel de Gestión de Accesos
// Esta función corre en el servidor de Vercel (nunca en el navegador
// del usuario), porque es la única que puede usar la "service_role key"
// de Supabase: la llave maestra que permite crear/eliminar usuarios de
// verdad y cambiarles la contraseña. Esa llave NUNCA debe estar en
// ningún archivo .html ni visible desde el navegador — por eso vive
// aquí, como variable de entorno (process.env.SUPABASE_SERVICE_ROLE_KEY)
// configurada directamente en Vercel, nunca escrita en este código.
//
// Antes de hacer cualquier cosa, esta función verifica que quien está
// llamando (el token que manda panel-accesos.html) es realmente el
// Super Administrador. Si no lo es, rechaza la solicitud.
// ============================================================

const { exigirEquipo, responderFallo } = require('./_seguridad');

const SEDES = ['Chigorodó', 'Belén de Bajirá', 'Ambas'];
const MENSAJE_CLAVE = 'La contraseña debe tener al menos 10 caracteres, con letras y números, y no ser una clave común';
const claveSegura = c => { c = String(c || ''); return c.length >= 10 && c.length <= 72 && /[a-záéíóúñ]/i.test(c) && /\d/.test(c) && !/^(bioplanta|agrotienda|chigorodo|bajira|password|contrase|qwerty|123456)/i.test(c); };

// Un administrador no puede tocar la cuenta de otro administrador.
async function esAjenoYAdmin(sbAdmin, id, miId) {
  if (id === miId) return false;
  const { data } = await sbAdmin.from('perfiles').select('es_super_admin').eq('id', id).maybeSingle();
  return !!(data && data.es_super_admin);
}
const anotar = (sbAdmin, quien, accion, registro) => sbAdmin.from('registro_seguridad').insert({ quien, accion, tabla: 'usuarios', registro }).then(() => {}, () => {});

module.exports = async (req, res) => {
  let sbAdmin;

  try {
    // Sesión válida y perfil activo, revisados en el servidor.
    const quien = await exigirEquipo(req, res);
    if (!quien) return;
    sbAdmin = quien.sbAdmin;
    if (!quien.perfil.es_super_admin) return res.status(403).json({ error: 'Solo el Super Administrador puede hacer esto' });
    const userData = { user: quien.usuario };

    const body = req.body || {};
    const accion = body.accion;

    // -------------------------------------------------------
    // Crear un nuevo empleado: crea el usuario de acceso (auth)
    // y su fila en la tabla perfiles.
    // -------------------------------------------------------
    if (accion === 'crear_usuario') {
      const { email, password, nombre, cargo, sede } = body;
      if (!email || !password || !nombre || !cargo || !sede) {
        return res.status(400).json({ error: 'Faltan datos del nuevo empleado' });
      }
      if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || String(nombre).length > 100 || String(cargo).length > 100 || !SEDES.includes(sede)) {
        return res.status(400).json({ error: 'Revisa el correo, el nombre, el cargo y la sede' });
      }
      if (!claveSegura(password)) {
        return res.status(400).json({ error: MENSAJE_CLAVE });
      }

      const { data: nuevoUsuario, error: createError } = await sbAdmin.auth.admin.createUser({
        email,
        password,
        email_confirm: true,
      });

      if (createError) {
        return res.status(400).json({ error: /already|registered|exists/i.test(createError.message) ? 'Ese correo ya tiene usuario' : 'No se pudo crear el usuario. Revisa el correo.' });
      }

      const nuevoId = nuevoUsuario.user.id;

      const { error: perfilInsertError } = await sbAdmin.from('perfiles').insert({
        id: nuevoId,
        nombre,
        cargo,
        sede,
        es_super_admin: false,
        activo: true,
      });

      if (perfilInsertError) {
        // Si falla crear el perfil, se deshace la creación del usuario
        // para no dejar un usuario de acceso "huérfano" sin perfil.
        await sbAdmin.auth.admin.deleteUser(nuevoId);
        return res.status(400).json({ error: 'No se pudo crear el perfil' });
      }

      await anotar(sbAdmin, quien.perfil.nombre, 'crear usuario', nuevoId);
      return res.status(200).json({ ok: true, id: nuevoId });
    }

    // -------------------------------------------------------
    // Eliminar un empleado: borra su usuario de acceso (auth).
    // Como perfiles.id y permisos_modulo.perfil_id están configurados
    // con "on delete cascade", su perfil y sus permisos se borran
    // automáticamente al mismo tiempo.
    // -------------------------------------------------------
    if (accion === 'eliminar_usuario') {
      const { id } = body;
      if (!id) return res.status(400).json({ error: 'Falta el id del empleado' });
      if (id === userData.user.id) {
        return res.status(400).json({ error: 'No puedes eliminar tu propio usuario' });
      }

      if (await esAjenoYAdmin(sbAdmin, id, userData.user.id)) return res.status(403).json({ error: 'No puedes eliminar a otro administrador' });
      const { error: deleteError } = await sbAdmin.auth.admin.deleteUser(id);
      if (deleteError) {
        return res.status(400).json({ error: 'No se pudo eliminar el usuario' });
      }
      await anotar(sbAdmin, quien.perfil.nombre, 'eliminar usuario', id);
      return res.status(200).json({ ok: true });
    }

    // -------------------------------------------------------
    // Restablecer la contraseña de un empleado existente.
    // -------------------------------------------------------
    if (accion === 'resetear_password') {
      const { id, password } = body;
      if (!id || !password) return res.status(400).json({ error: 'Faltan datos' });
      if (!claveSegura(password)) {
        return res.status(400).json({ error: MENSAJE_CLAVE });
      }

      if (await esAjenoYAdmin(sbAdmin, id, userData.user.id)) return res.status(403).json({ error: 'No puedes cambiar la clave de otro administrador' });
      const { error: updateError } = await sbAdmin.auth.admin.updateUserById(id, { password });
      if (updateError) {
        return res.status(400).json({ error: 'No se pudo cambiar la contraseña' });
      }
      await anotar(sbAdmin, quien.perfil.nombre, 'restablecer clave', id);
      return res.status(200).json({ ok: true });
    }

    return res.status(400).json({ error: 'Acción no reconocida' });
  } catch (e) {
    return responderFallo(res, 'usuarios', e);
  }
};
