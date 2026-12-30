// Revisión común de las funciones del servidor. El guion bajo del nombre hace
// que Vercel no la publique como una dirección propia.
const { createClient } = require('@supabase/supabase-js');

const SUPABASE_URL = 'https://fpqogvxssnoarzgxcitc.supabase.co';

// Devuelve { sbAdmin, usuario, perfil } o responde el error y devuelve null.
// Exige sesión válida y perfil ACTIVO: quien fue desactivado no entra, aunque
// su sesión siga abierta.
async function exigirEquipo(req, res) {
  res.setHeader('Cache-Control', 'no-store');
  if (req.method !== 'POST') { res.status(405).json({ error: 'Método no permitido' }); return null; }
  const llave = process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (!llave) { console.error('Falta SUPABASE_SERVICE_ROLE_KEY'); res.status(500).json({ error: 'El servidor no está configurado. Avisa al administrador.' }); return null; }
  const token = (req.headers.authorization || '').replace(/^Bearer /, '').trim();
  if (!token) { res.status(401).json({ error: 'Falta autenticación' }); return null; }
  const sbAdmin = createClient(SUPABASE_URL, llave, { auth: { autoRefreshToken: false, persistSession: false } });
  const { data, error } = await sbAdmin.auth.getUser(token);
  if (error || !data || !data.user) { res.status(401).json({ error: 'Sesión inválida, vuelve a iniciar sesión' }); return null; }
  const { data: perfil } = await sbAdmin.from('perfiles').select('nombre, cargo, sede, es_super_admin, activo').eq('id', data.user.id).maybeSingle();
  if (!perfil || !perfil.activo) { res.status(403).json({ error: 'Tu usuario no está activo' }); return null; }
  return { sbAdmin, usuario: data.user, perfil };
}

// El detalle queda en los registros de Vercel; a la pantalla va un mensaje sin
// nombres de tablas ni de columnas.
function responderFallo(res, donde, e) {
  console.error(`[${donde}]`, (e && e.code) || '', (e && e.message) || e);
  return res.status(500).json({ error: 'No se pudo completar. Intenta de nuevo; si sigue fallando, avisa al administrador.' });
}

module.exports = { exigirEquipo, responderFallo };
